/* iOS 沙盒路径、UIScene 生命周期、前后台暂停、常亮防锁屏与半透明虚拟触控手柄桥接 */
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#include <TargetConditionals.h>
#include <os/lock.h>
#include <stdatomic.h>
#include <stdint.h>
#include <string.h>
#include <math.h>

extern void ds_pause(int paused);
extern int rt_cheat_hp;
extern int rt_cheat_ammo;

/* ---- 前后台状态与防锁屏 ---- */

static _Atomic int g_ios_bg = 0;

static UIWindowScene *g_sh4_scene = nil;

int ios_is_background(void) {
    int bg = atomic_load_explicit(&g_ios_bg, memory_order_acquire);
    /* 若主线程检测到当前 Scene 实际处于前台激活态，自动纠偏状态位防止前后台事件乱序死等 */
    if (bg && [NSThread isMainThread] && g_sh4_scene &&
        g_sh4_scene.activationState == UISceneActivationStateForegroundActive) {
        atomic_store_explicit(&g_ios_bg, 0, memory_order_release);
        return 0;
    }
    return bg;
}

void ios_set_background(int bg) {
    atomic_store_explicit(&g_ios_bg, bg ? 1 : 0, memory_order_release);
}

static void ios_apply_idle_timer(BOOL playing) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [UIApplication sharedApplication].idleTimerDisabled = playing;
    });
}

/* ---- 虚拟触控手柄共享状态 (与 dinput.c 按钮位一一对应) ----
 * axes[0..3]: LEFTX, LEFTY, RIGHTX, RIGHTY (-32768..32767)
 * buttons bitmask:
 *   0=X, 1=A, 2=B, 3=Y, 4=L1(LB), 5=R1(RB), 6=L2(LT), 7=R2(RT), 8=SELECT, 9=START
 */

static os_unfair_lock g_vpad_lock = OS_UNFAIR_LOCK_INIT;
static int16_t g_vpad_axes[4] = {0, 0, 0, 0};
static uint16_t g_vpad_buttons = 0;
static uint8_t g_vpad_dpad = 0;
static _Atomic int g_hw_pad_connected = 0;

void ios_vpad_state(int16_t axes[4], uint16_t *buttons, uint8_t *dpad) {
    os_unfair_lock_lock(&g_vpad_lock);
    if (axes) memcpy(axes, g_vpad_axes, sizeof(g_vpad_axes));
    if (buttons) *buttons = g_vpad_buttons;
    if (dpad) *dpad = g_vpad_dpad;
    os_unfair_lock_unlock(&g_vpad_lock);
}

/* ---- UIKit 半透明虚拟触控手柄覆盖层 ---- */

#define VPAD_BTN_COUNT 15

typedef struct {
    const char *label;
    int bit;        /* >=0: 普通按键位; -1: 十字方向键 */
    uint8_t dpadBit;/* 1=UP, 2=DOWN, 4=LEFT, 8=RIGHT */
    CGRect frame;
    BOOL pill;
    BOOL toggle;    /* YES: 点按切换锁定（左手举武器 AIM -> R1 / bit 5） */
} VPadBtn;

@interface SH4TouchOverlayView : UIView {
    VPadBtn _btns[VPAD_BTN_COUNT];
    /* 左摇杆（移动） */
    CGRect _lstickZone;
    CGPoint _lstickCenter;
    CGFloat _lstickRadius;
    CGPoint _lstickKnob;
    UITouch *_lstickTouch;
    /* 右摇杆（视角） */
    CGRect _rstickZone;
    CGPoint _rstickCenter;
    CGFloat _rstickRadius;
    CGPoint _rstickKnob;
    UITouch *_rstickTouch;

    NSMapTable<UITouch *, NSNumber *> *_btnTouches;
    UIButton *_toggleBtn;
    UIButton *_cheatBtn;
    BOOL _controlsVisible;
    BOOL _userToggled;
    BOOL _aimLocked;
    uint16_t _pressedMask;
    uint8_t _pressedDpad;
}
- (void)syncHardwarePadVisibility:(BOOL)hwConnected;
@end

@implementation SH4TouchOverlayView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.multipleTouchEnabled = YES;
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _btnTouches = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsWeakMemory
                                            valueOptions:NSPointerFunctionsStrongMemory];
        _controlsVisible = YES;
        _userToggled = NO;
        _aimLocked = NO;

        const char *labels[VPAD_BTN_COUNT] = {"X", "A", "B", "Y", "L1", "R1", "L2", "R2", "SEL", "STA", "AIM", "▲", "▼", "◄", "►"};
        int bits[VPAD_BTN_COUNT]           = { 0,   1,   2,   3,   4,    5,    6,    7,    8,     9,     5,    -1,  -1,  -1,  -1 };
        uint8_t dpads[VPAD_BTN_COUNT]      = { 0,   0,   0,   0,   0,    0,    0,    0,    0,     0,     0,     1,   2,   4,   8 };
        BOOL pills[VPAD_BTN_COUNT]         = {NO,  NO,  NO,  NO,  YES,  YES,  YES,  YES,  YES,   YES,   YES,  YES, YES, YES, YES};
        BOOL toggles[VPAD_BTN_COUNT]       = {NO,  NO,  NO,  NO,  NO,   NO,   NO,   NO,   NO,    NO,    YES,  NO,  NO,  NO,  NO };
        for (int i = 0; i < VPAD_BTN_COUNT; i++) {
            _btns[i].label = labels[i];
            _btns[i].bit = bits[i];
            _btns[i].dpadBit = dpads[i];
            _btns[i].pill = pills[i];
            _btns[i].toggle = toggles[i];
            _btns[i].frame = CGRectZero;
        }

        _toggleBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [_toggleBtn setTitle:@"PAD" forState:UIControlStateNormal];
        _toggleBtn.titleLabel.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightBold];
        [_toggleBtn setTitleColor:[UIColor colorWithWhite:1.0 alpha:0.85] forState:UIControlStateNormal];
        _toggleBtn.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.45];
        _toggleBtn.layer.cornerRadius = 8.0;
        _toggleBtn.layer.borderWidth = 1.0;
        _toggleBtn.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.28].CGColor;
        [_toggleBtn addTarget:self action:@selector(onTogglePad:) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_toggleBtn];

        _cheatBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [_cheatBtn setTitle:@"CHT" forState:UIControlStateNormal];
        _cheatBtn.titleLabel.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightBold];
        _cheatBtn.layer.cornerRadius = 8.0;
        _cheatBtn.layer.borderWidth = 1.0;
        [_cheatBtn addTarget:self action:@selector(onCheatMenu:) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_cheatBtn];
        [self refreshCheatButtonStyle];
    }
    return self;
}

- (void)refreshCheatButtonStyle {
    BOOL active = (rt_cheat_hp != 0) || (rt_cheat_ammo != 0);
    [_cheatBtn setTitleColor:(active ? [UIColor colorWithRed:1.0 green:0.86 blue:0.35 alpha:0.95]
                                     : [UIColor colorWithWhite:1.0 alpha:0.85])
                    forState:UIControlStateNormal];
    _cheatBtn.backgroundColor = active
        ? [UIColor colorWithRed:0.55 green:0.32 blue:0.04 alpha:0.62]
        : [UIColor colorWithWhite:0.08 alpha:0.45];
    _cheatBtn.layer.borderColor = (active ? [UIColor colorWithRed:1.0 green:0.78 blue:0.25 alpha:0.85]
                                          : [UIColor colorWithWhite:1.0 alpha:0.28]).CGColor;
}

- (void)onCheatMenu:(id)sender {
    (void)sender;
    UIViewController *vc = self.window.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    if (!vc) return;
    NSString *hpTitle = [NSString stringWithFormat:@"无限生命：%@", rt_cheat_hp ? @"已开启" : @"已关闭"];
    NSString *ammoTitle = [NSString stringWithFormat:@"无限弹药：%@", rt_cheat_ammo ? @"已开启" : @"已关闭"];
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"金手指 (Cheats)"
                                                                message:@"即时生效，随时可开关"
                                                         preferredStyle:UIAlertControllerStyleActionSheet];
    [ac addAction:[UIAlertAction actionWithTitle:hpTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        (void)a;
        rt_cheat_hp = !rt_cheat_hp;
        [self refreshCheatButtonStyle];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:ammoTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        (void)a;
        rt_cheat_ammo = !rt_cheat_ammo;
        [self refreshCheatButtonStyle];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
    if (ac.popoverPresentationController) {
        ac.popoverPresentationController.sourceView = _cheatBtn;
        ac.popoverPresentationController.sourceRect = _cheatBtn.bounds;
    }
    [vc presentViewController:ac animated:YES completion:nil];
}

- (void)onTogglePad:(id)sender {
    (void)sender;
    _userToggled = YES;
    _controlsVisible = !_controlsVisible;
    if (!_controlsVisible) {
        [self clearAllInputs];
    }
    _toggleBtn.alpha = _controlsVisible ? 0.85 : 0.35;
    [self setNeedsDisplay];
}

- (void)syncHardwarePadVisibility:(BOOL)hwConnected {
    if (_userToggled) return;
    BOOL want = !hwConnected;
    if (_controlsVisible != want) {
        _controlsVisible = want;
        if (!_controlsVisible) [self clearAllInputs];
        _toggleBtn.alpha = _controlsVisible ? 0.85 : 0.35;
        [self setNeedsDisplay];
    }
}

- (void)clearAllInputs {
    _lstickTouch = nil;
    _lstickKnob = _lstickCenter;
    _rstickTouch = nil;
    _rstickKnob = _rstickCenter;
    [_btnTouches removeAllObjects];
    _aimLocked = NO;
    _pressedMask = 0;
    _pressedDpad = 0;
    os_unfair_lock_lock(&g_vpad_lock);
    g_vpad_axes[0] = g_vpad_axes[1] = g_vpad_axes[2] = g_vpad_axes[3] = 0;
    g_vpad_buttons = 0;
    g_vpad_dpad = 0;
    os_unfair_lock_unlock(&g_vpad_lock);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    UIEdgeInsets sa = self.safeAreaInsets;
    CGFloat left = MAX(sa.left, 20.0);
    CGFloat right = MAX(sa.right, 20.0);
    CGFloat top = MAX(sa.top, 10.0);
    CGFloat bottom = MAX(sa.bottom, 12.0);
    CGFloat w = b.size.width;
    CGFloat h = b.size.height;

    /* 顶部栏：居中 SELECT / START，右上角 CHT / PAD 按钮 */
    CGFloat pw = 54.0, ph = 28.0;
    _btns[8].frame = CGRectMake(w * 0.5 - pw - 8.0, top + 6.0, pw, ph);         /* SEL */
    _btns[9].frame = CGRectMake(w * 0.5 + 8.0, top + 6.0, pw, ph);              /* STA */
    _toggleBtn.frame = CGRectMake(w - right - 44.0, top + 6.0, 44.0, 28.0);
    _cheatBtn.frame = CGRectMake(w - right - 44.0 - 8.0 - 44.0, top + 6.0, 44.0, 28.0);
    [self refreshCheatButtonStyle];

    /* 左下角：左摇杆（移动） */
    _lstickRadius = 48.0;
    _lstickCenter = CGPointMake(left + _lstickRadius + 8.0, h - bottom - _lstickRadius - 12.0);
    _lstickZone = CGRectMake(_lstickCenter.x - _lstickRadius - 18.0,
                             _lstickCenter.y - _lstickRadius - 18.0,
                             (_lstickRadius + 18.0) * 2.0,
                             (_lstickRadius + 18.0) * 2.0);
    if (!_lstickTouch) _lstickKnob = _lstickCenter;

    /* 左下内侧：十字方向键（快捷切换武器/道具、菜单导航） */
    CGFloat dw = 36.0, dh = 32.0, dg = 34.0;
    CGFloat dcx = _lstickCenter.x + _lstickRadius + 68.0;
    CGFloat dcy = h - bottom - 56.0;
    _btns[11].frame = CGRectMake(dcx - dw * 0.5, dcy - dg - dh * 0.5, dw, dh);  /* UP */
    _btns[12].frame = CGRectMake(dcx - dw * 0.5, dcy + dg - dh * 0.5, dw, dh);  /* DOWN */
    _btns[13].frame = CGRectMake(dcx - dg - dw * 0.5, dcy - dh * 0.5, dw, dh);  /* LEFT */
    _btns[14].frame = CGRectMake(dcx + dg - dw * 0.5, dcy - dh * 0.5, dw, dh);  /* RIGHT */

    /* 左侧摇杆正上方：L1 / L2 与 AIM（R1 举武器瞄准锁定） */
    CGFloat sw = 58.0, sh = 38.0;
    CGFloat lRowY = _lstickCenter.y - _lstickRadius - sh - 16.0;
    _btns[4].frame = CGRectMake(left + 4.0, lRowY, sw, sh);                     /* L1 */
    _btns[6].frame = CGRectMake(left + 4.0 + sw + 8.0, lRowY, sw, sh);          /* L2 */
    _btns[10].frame = CGRectMake(left + 4.0, lRowY - sh - 10.0, sw * 2.0 + 8.0, sh); /* AIM (R1 举武器锁定) */

    /* 右下角：菱形四键 (X左, A下, B右, Y上) */
    CGFloat bs = 50.0;
    CGFloat sp = 46.0;
    CGFloat cx = w - right - 74.0;
    CGFloat cy = h - bottom - 76.0;
    _btns[0].frame = CGRectMake(cx - sp - bs * 0.5, cy - bs * 0.5, bs, bs);     /* X */
    _btns[1].frame = CGRectMake(cx - bs * 0.5, cy + sp - bs * 0.5, bs, bs);     /* A */
    _btns[2].frame = CGRectMake(cx + sp - bs * 0.5, cy - bs * 0.5, bs, bs);     /* B */
    _btns[3].frame = CGRectMake(cx - bs * 0.5, cy - sp - bs * 0.5, bs, bs);     /* Y */

    /* 右侧菱形四键正上方：R1 / R2（支持右手食指按住或常规点按） */
    CGFloat rRowY = cy - sp - bs * 0.5 - sh - 14.0;
    _btns[5].frame = CGRectMake(cx - sw - 4.0, rRowY, sw, sh);                  /* R1 */
    _btns[7].frame = CGRectMake(cx + 4.0, rRowY, sw, sh);                       /* R2 */

    /* 右下内侧：右摇杆（视角控制，与 X 键保持清晰间距） */
    _rstickRadius = 42.0;
    _rstickCenter = CGPointMake(cx - sp - bs * 0.5 - _rstickRadius - 32.0,
                                h - bottom - _rstickRadius - 16.0);
    _rstickZone = CGRectMake(_rstickCenter.x - _rstickRadius - 18.0,
                             _rstickCenter.y - _rstickRadius - 18.0,
                             (_rstickRadius + 18.0) * 2.0,
                             (_rstickRadius + 18.0) * 2.0);
    if (!_rstickTouch) _rstickKnob = _rstickCenter;

    [self setNeedsDisplay];
}

- (int)buttonIndexAtPoint:(CGPoint)p {
    for (int i = 0; i < VPAD_BTN_COUNT; i++) {
        CGRect hit = CGRectInset(_btns[i].frame, -6.0, -6.0);
        if (CGRectContainsPoint(hit, p)) return i;
    }
    return -1;
}

/* 仅拦截虚拟按键与双摇杆区域的触摸；屏幕空白处透传给 SDL（如启动画面点击继续） */
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    CGPoint tp = [self convertPoint:point toView:_toggleBtn];
    if ([_toggleBtn pointInside:tp withEvent:event]) return _toggleBtn;
    CGPoint cp = [self convertPoint:point toView:_cheatBtn];
    if ([_cheatBtn pointInside:cp withEvent:event]) return _cheatBtn;
    if (!_controlsVisible) return nil;
    if ([self buttonIndexAtPoint:point] >= 0 ||
        CGRectContainsPoint(_lstickZone, point) ||
        CGRectContainsPoint(_rstickZone, point)) {
        return self;
    }
    return nil;
}

static int16_t stick_axis_val(CGFloat delta, CGFloat radius) {
    CGFloat v = delta / radius;
    if (fabs(v) < 0.12) return 0;
    if (v > 1.0) v = 1.0;
    else if (v < -1.0) v = -1.0;
    return (int16_t)(v * 32767.0);
}

- (void)commitState {
    uint16_t mask = _aimLocked ? (uint16_t)(1u << 5) : 0; /* AIM 锁定时持续按住 R1 */
    uint8_t dpad = 0;
    for (UITouch *t in _btnTouches) {
        NSNumber *idx = [_btnTouches objectForKey:t];
        if (idx) {
            int bi = idx.intValue;
            if (bi >= 0 && bi < VPAD_BTN_COUNT) {
                if (_btns[bi].bit >= 0) mask |= (uint16_t)(1u << _btns[bi].bit);
                else dpad |= _btns[bi].dpadBit;
            }
        }
    }
    _pressedMask = mask;
    _pressedDpad = dpad;

    int16_t lx = _lstickTouch ? stick_axis_val(_lstickKnob.x - _lstickCenter.x, _lstickRadius) : 0;
    int16_t ly = _lstickTouch ? stick_axis_val(_lstickKnob.y - _lstickCenter.y, _lstickRadius) : 0;
    int16_t rx = _rstickTouch ? stick_axis_val(_rstickKnob.x - _rstickCenter.x, _rstickRadius) : 0;
    int16_t ry = _rstickTouch ? stick_axis_val(_rstickKnob.y - _rstickCenter.y, _rstickRadius) : 0;

    os_unfair_lock_lock(&g_vpad_lock);
    g_vpad_axes[0] = lx;
    g_vpad_axes[1] = ly;
    g_vpad_axes[2] = rx;
    g_vpad_axes[3] = ry;
    g_vpad_buttons = mask;
    g_vpad_dpad = dpad;
    os_unfair_lock_unlock(&g_vpad_lock);
    [self setNeedsDisplay];
}

static CGPoint clamp_knob(CGPoint p, CGPoint center, CGFloat radius) {
    CGFloat dx = p.x - center.x;
    CGFloat dy = p.y - center.y;
    CGFloat dist = hypot(dx, dy);
    if (dist > radius) {
        dx = dx / dist * radius;
        dy = dy / dist * radius;
    }
    return CGPointMake(center.x + dx, center.y + dy);
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    if (!_controlsVisible) return;
    for (UITouch *t in touches) {
        CGPoint p = [t locationInView:self];
        int bi = [self buttonIndexAtPoint:p];
        if (bi >= 0) {
            if (_btns[bi].toggle) {
                _aimLocked = !_aimLocked;
            } else {
                [_btnTouches setObject:@(bi) forKey:t];
            }
            continue;
        }
        if (!_lstickTouch && CGRectContainsPoint(_lstickZone, p)) {
            _lstickTouch = t;
            _lstickKnob = clamp_knob(p, _lstickCenter, _lstickRadius);
            continue;
        }
        if (!_rstickTouch && CGRectContainsPoint(_rstickZone, p)) {
            _rstickTouch = t;
            _rstickKnob = clamp_knob(p, _rstickCenter, _rstickRadius);
            continue;
        }
    }
    [self commitState];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    if (!_controlsVisible) return;
    for (UITouch *t in touches) {
        CGPoint p = [t locationInView:self];
        if (t == _lstickTouch) {
            _lstickKnob = clamp_knob(p, _lstickCenter, _lstickRadius);
        } else if (t == _rstickTouch) {
            _rstickKnob = clamp_knob(p, _rstickCenter, _rstickRadius);
        } else if ([_btnTouches objectForKey:t]) {
            int bi = [self buttonIndexAtPoint:p];
            if (bi >= 0 && !_btns[bi].toggle) [_btnTouches setObject:@(bi) forKey:t];
            else [_btnTouches removeObjectForKey:t];
        }
    }
    [self commitState];
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    for (UITouch *t in touches) {
        if (t == _lstickTouch) {
            _lstickTouch = nil;
            _lstickKnob = _lstickCenter;
        } else if (t == _rstickTouch) {
            _rstickTouch = nil;
            _rstickKnob = _rstickCenter;
        }
        [_btnTouches removeObjectForKey:t];
    }
    [self commitState];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self touchesEnded:touches withEvent:event];
}

- (void)drawStick:(CGContextRef)ctx center:(CGPoint)c radius:(CGFloat)r knob:(CGPoint)k active:(BOOL)active tag:(NSString *)tag {
    CGRect baseRect = CGRectMake(c.x - r, c.y - r, r * 2.0, r * 2.0);
    CGContextSetFillColorWithColor(ctx, [UIColor colorWithWhite:0.06 alpha:0.28].CGColor);
    CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithWhite:1.0 alpha:0.32].CGColor);
    CGContextSetLineWidth(ctx, 1.5);
    CGContextFillEllipseInRect(ctx, baseRect);
    CGContextStrokeEllipseInRect(ctx, baseRect);

    CGFloat kr = r * 0.44;
    CGRect knobRect = CGRectMake(k.x - kr, k.y - kr, kr * 2.0, kr * 2.0);
    CGContextSetFillColorWithColor(ctx, [UIColor colorWithWhite:1.0 alpha:active ? 0.55 : 0.30].CGColor);
    CGContextFillEllipseInRect(ctx, knobRect);

    if (tag) {
        NSDictionary *attrs = @{
            NSFontAttributeName: [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightBold],
            NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0 alpha:0.75]
        };
        CGSize ts = [tag sizeWithAttributes:attrs];
        [tag drawAtPoint:CGPointMake(k.x - ts.width * 0.5, k.y - ts.height * 0.5) withAttributes:attrs];
    }
}

- (void)drawRect:(CGRect)rect {
    (void)rect;
    if (!_controlsVisible) return;
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;

    [self drawStick:ctx center:_lstickCenter radius:_lstickRadius knob:_lstickKnob active:(_lstickTouch != nil) tag:@"L"];
    [self drawStick:ctx center:_rstickCenter radius:_rstickRadius knob:_rstickKnob active:(_rstickTouch != nil) tag:@"R"];

    NSDictionary *textAttrs = @{
        NSFontAttributeName: [UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightSemibold],
        NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0 alpha:0.90]
    };
    for (int i = 0; i < VPAD_BTN_COUNT; i++) {
        BOOL active = _btns[i].toggle ? _aimLocked
            : (_btns[i].bit >= 0 ? ((_pressedMask & (1u << _btns[i].bit)) != 0)
                                 : ((_pressedDpad & _btns[i].dpadBit) != 0));
        CGRect r = _btns[i].frame;
        UIBezierPath *path = _btns[i].pill
            ? [UIBezierPath bezierPathWithRoundedRect:r cornerRadius:r.size.height * 0.42]
            : [UIBezierPath bezierPathWithOvalInRect:r];
        UIColor *fill = active
            ? [UIColor colorWithRed:0.86 green:0.18 blue:0.14 alpha:0.68]
            : [UIColor colorWithWhite:0.06 alpha:0.32];
        UIColor *stroke = [UIColor colorWithWhite:1.0 alpha:active ? 0.90 : 0.36];
        [fill setFill];
        [stroke setStroke];
        path.lineWidth = 1.5;
        [path fill];
        [path stroke];

        NSString *txt = (_btns[i].toggle && _aimLocked)
            ? @"AIM ON"
            : [NSString stringWithUTF8String:_btns[i].label];
        CGSize ts = [txt sizeWithAttributes:textAttrs];
        CGPoint tp = CGPointMake(CGRectGetMidX(r) - ts.width * 0.5, CGRectGetMidY(r) - ts.height * 0.5);
        [txt drawAtPoint:tp withAttributes:textAttrs];
    }
}

@end

static SH4TouchOverlayView *g_vpad_overlay = nil;

static void ensure_overlay_on_window(UIWindow *win) {
    if (!win || win.hidden) return;
    if (!g_vpad_overlay) {
        g_vpad_overlay = [[SH4TouchOverlayView alloc] initWithFrame:win.bounds];
    }
    if (g_vpad_overlay.superview != win) {
        g_vpad_overlay.frame = win.bounds;
        [win addSubview:g_vpad_overlay];
    }
    [win bringSubviewToFront:g_vpad_overlay];
}

void ios_vpad_set_hw_connected(int connected) {
    int prev = atomic_exchange_explicit(&g_hw_pad_connected, connected ? 1 : 0, memory_order_acq_rel);
    if (prev != (connected ? 1 : 0)) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [g_vpad_overlay syncHardwarePadVisibility:(connected != 0)];
        });
    }
}

static void sync_active_scene_from_app(void) {
    if (g_sh4_scene) return;
    for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
        if ([s isKindOfClass:[UIWindowScene class]]) {
            g_sh4_scene = (UIWindowScene *)s;
            break;
        }
    }
}

void ios_wait_for_scene(void) {
    sync_active_scene_from_app();
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:2.0];
    while (!g_sh4_scene && [[NSDate date] compare:deadline] == NSOrderedAscending) {
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                                 beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        sync_active_scene_from_app();
    }
    if (g_sh4_scene && g_sh4_scene.activationState == UISceneActivationStateForegroundActive) {
        ios_set_background(0);
    }
}

static BOOL is_sdl_window(UIWindow *win) {
    if (!win.rootViewController) return NO;
    NSString *cls = NSStringFromClass([win.rootViewController class]);
    return [cls containsString:@"SDL_uikitviewcontroller"];
}

static void attach_windows_to_scene(UIWindowScene *scene) {
    if (!scene) return;
    for (UIWindow *win in scene.windows) {
        if (!win.hidden && is_sdl_window(win)) {
            [win makeKeyAndVisible];
            ensure_overlay_on_window(win);
        }
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    for (UIWindow *win in [UIApplication sharedApplication].windows) {
        if (win.windowScene != scene && is_sdl_window(win)) {
            win.windowScene = scene;
            [win makeKeyAndVisible];
            ensure_overlay_on_window(win);
        }
    }
#pragma clang diagnostic pop
}

void ios_attach_window_scene(void) {
    sync_active_scene_from_app();
    if (g_sh4_scene) attach_windows_to_scene(g_sh4_scene);
    ios_apply_idle_timer(YES);
}

@interface SH4SceneDelegate : UIResponder <UIWindowSceneDelegate>
@end

@implementation SH4SceneDelegate

+ (void)load {
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserverForName:UIWindowDidBecomeVisibleNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *note) {
        UIWindow *win = note.object;
        if ([win isKindOfClass:[UIWindow class]] && is_sdl_window(win)) {
            if (g_sh4_scene && win.windowScene != g_sh4_scene) {
                win.windowScene = g_sh4_scene;
                [win makeKeyAndVisible];
            }
            ensure_overlay_on_window(win);
        }
    }];
    [nc addObserverForName:UIApplicationWillResignActiveNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *note) {
        (void)note;
        ios_set_background(1);
        ds_pause(1);
        ios_apply_idle_timer(NO);
    }];
    [nc addObserverForName:UIApplicationDidEnterBackgroundNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *note) {
        (void)note;
        ios_set_background(1);
        ds_pause(1);
        ios_apply_idle_timer(NO);
    }];
    [nc addObserverForName:UIApplicationDidBecomeActiveNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *note) {
        (void)note;
        ios_set_background(0);
        ds_pause(0);
        ios_apply_idle_timer(YES);
    }];
}

- (void)scene:(UIScene *)scene
    willConnectToSession:(UISceneSession *)session
                 options:(UISceneConnectionOptions *)connectionOptions {
    (void)session;
    (void)connectionOptions;
    if ([scene isKindOfClass:[UIWindowScene class]]) {
        g_sh4_scene = (UIWindowScene *)scene;
        ios_set_background(0);
        ios_apply_idle_timer(YES);
        attach_windows_to_scene(g_sh4_scene);
    }
}

- (void)sceneWillResignActive:(UIScene *)scene {
    (void)scene;
    ios_set_background(1);
    ds_pause(1);
    ios_apply_idle_timer(NO);
}

- (void)sceneDidEnterBackground:(UIScene *)scene {
    (void)scene;
    ios_set_background(1);
    ds_pause(1);
    ios_apply_idle_timer(NO);
}

- (void)sceneWillEnterForeground:(UIScene *)scene {
    (void)scene;
    ios_set_background(0);
    ds_pause(0);
    ios_apply_idle_timer(YES);
}

- (void)sceneDidBecomeActive:(UIScene *)scene {
    if ([scene isKindOfClass:[UIWindowScene class]]) {
        g_sh4_scene = (UIWindowScene *)scene;
        ios_set_background(0);
        ds_pause(0);
        ios_apply_idle_timer(YES);
        attach_windows_to_scene(g_sh4_scene);
    }
}

@end

const char *ios_documents_dir(void) {
    static char buf[512];
    if (buf[0]) return buf;
    @autoreleasepool {
        NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(
            NSDocumentDirectory, NSUserDomainMask, YES);
        NSString *docs = paths.firstObject;
        if (docs) {
            NSFileManager *fm = [NSFileManager defaultManager];
            NSString *saveDir = [docs stringByAppendingPathComponent:@"save"];
            [fm createDirectoryAtPath:saveDir
          withIntermediateDirectories:YES
                           attributes:nil
                                error:nil];
            strlcpy(buf, docs.fileSystemRepresentation, sizeof(buf));
        } else {
            strlcpy(buf, ".", sizeof(buf));
        }
    }
    return buf;
}
