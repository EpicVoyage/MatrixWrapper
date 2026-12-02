/**
 * MatrixFixed: runs the Matrix screensaver by Monroe Williams with a fix for random black screens.
 *
 * macOS sometimes attaches a screensaver view to its window before that window is on a screen.
 * When that happens, the view's Metal layer gets a contentsScale of 0. Matrix keeps drawing, but
 * the window compositor scales every frame down to nothing, so the display stays black. AppKit
 * only updates the scale when the window's backing scale changes, which never happens on a 1x
 * display, so the layer stays at 0 for the whole run.
 *
 * This bundle loads an unmodified copy of Matrix.saver from its own Resources folder. Its
 * principal class hands out real Matrix views, so Matrix runs as it normally would. The only
 * change is a wrapper around -animateOneFrame that resets the layer scale to the window's scale
 * whenever the two disagree.
 */

#import <ScreenSaver/ScreenSaver.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <os/log.h>

static NSString * const MATRIX_VIEW_CLASS = @"org_indirect_screensaver_Matrix";

static os_log_t fix_log;
static Class matrix_view_class;
static IMP orig_animate;

#pragma mark - Fix

/**
 * Sets the render view's layer scale to its window's scale when the two disagree.
 *
 * @param view The Matrix view.
 * @return BOOL YES if the scale was changed.
 */
static BOOL fix_layer_scale(NSView *view)
{
	BOOL ret = NO;
	NSWindow *w = view.window;
	NSView *render;
	CALayer *layer;
	CGFloat want;

	// A window without a screen has no real scale yet, so wait for a later frame.
	if ((w == nil) || (w.screen == nil) || ![view respondsToSelector:@selector(renderView)]) {
		return ret;
	}
	render = ((id (*)(id, SEL))objc_msgSend)(view, @selector(renderView));
	layer = render.layer;
	want = w.backingScaleFactor;
	if ((layer != nil) && (want > 0) && (layer.contentsScale != want)) {
		os_log(fix_log, "Reset layer scale from %.1f to %.1f on %{public}@.", layer.contentsScale, want,
			w.screen.localizedName);
		layer.contentsScale = want;
		ret = YES;
	}
	return ret;
}

/**
 * Replaces Matrix's -animateOneFrame: checks the layer scale, then runs the original.
 *
 * The check is one comparison per frame, so it costs nothing noticeable.
 *
 * @param self The Matrix view.
 * @param _cmd The selector.
 * @return void
 */
static void fix_animate(id self, SEL _cmd)
{
	fix_layer_scale(self);
	((void (*)(id, SEL))orig_animate)(self, _cmd);
	return;
}

#pragma mark - Principal class

/**
 * The bundle's principal class. It loads the embedded Matrix.saver, wraps -animateOneFrame, and
 * returns Matrix instances from +allocWithZone:, so the screensaver host ends up running Matrix.
 */
@interface MatrixFixed : ScreenSaverView
@end

@implementation MatrixFixed

/**
 * Loads the embedded Matrix bundle and installs the wrapper. Runs once when this bundle loads.
 *
 * If anything is missing, it logs why and leaves Matrix unwrapped or unloaded.
 *
 * @return void
 */
+ (void)load
{
	NSString *path;
	NSBundle *matrix;
	NSError *err = nil;
	Method m;

	fix_log = os_log_create("matrixfixed", "fix");
	path = [[NSBundle bundleForClass:self] pathForResource:@"Matrix" ofType:@"saver"];
	matrix = path ? [NSBundle bundleWithPath:path] : nil;
	if ((matrix == nil) || ![matrix loadAndReturnError:&err]) {
		os_log_error(fix_log, "Could not load Matrix.saver from %{public}@: %{public}@", path, err);
		return;
	}
	matrix_view_class = NSClassFromString(MATRIX_VIEW_CLASS);
	if (matrix_view_class == nil) {
		os_log_error(fix_log, "Matrix.saver loaded, but it has no %{public}@ class.", MATRIX_VIEW_CLASS);
		return;
	}
	// Matrix implements -animateOneFrame itself, so this swaps its own method and not ScreenSaverView's.
	m = class_getInstanceMethod(matrix_view_class, @selector(animateOneFrame));
	if (m == NULL) {
		os_log_error(fix_log, "Matrix has no -animateOneFrame, so it will run without the fix.");
		return;
	}
	orig_animate = method_setImplementation(m, (IMP)fix_animate);
	os_log(fix_log, "Loaded Matrix from %{public}@ with the layer scale fix.", path);
	return;
}

/**
 * Hands out a Matrix view instead of a MatrixFixed view.
 *
 * @param zone Ignored, as in NSObject.
 * @return instancetype An uninitialized Matrix view, or a blank MatrixFixed view if Matrix didn't load.
 */
+ (instancetype)allocWithZone:(struct _NSZone *)zone
{
	id ret;

	if ((self == [MatrixFixed class]) && (matrix_view_class != nil)) {
		ret = [matrix_view_class allocWithZone:zone];
	} else {
		ret = [super allocWithZone:zone];
	}
	return ret;
}

@end
