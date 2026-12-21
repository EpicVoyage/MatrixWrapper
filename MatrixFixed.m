/**
 * MatrixFixed: runs the Matrix screensaver by Monroe Williams with a fix for random black screens.
 *
 * macOS sometimes attaches a screensaver view to its window before that window is on a screen.
 * When that happens, the view's Metal layer gets a contentsScale of 0. Matrix keeps drawing, but
 * the window compositor scales every frame down to nothing, so the display stays black. AppKit
 * only updates the scale when the window's backing scale changes, which never happens on a 1x
 * display, so the layer stays at 0 for the whole run.
 *
 * Matrix's settings also never stick. It saves them through ScreenSaverDefaults, and in the
 * legacyScreenSaver host those writes are dropped: synchronize returns YES, but nothing reaches
 * the preferences store, so every new process starts from the defaults.
 *
 * This bundle loads an unmodified copy of Matrix.saver from its own Resources folder. Its
 * principal class hands out real Matrix views, so Matrix runs as it normally would. It makes 3
 * changes: a wrapper around -animateOneFrame resets the layer scale to the window's scale whenever
 * the two disagree, -defaults returns a plain NSUserDefaults suite that does save, and
 * -startAnimation reloads settings that were saved after the view was created. The Options window
 * also shows this wrapper's version, so people can tell which build they have.
 */

#import <ScreenSaver/ScreenSaver.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <os/log.h>

static NSString * const MATRIX_VIEW_CLASS = @"org_indirect_screensaver_Matrix";
// This must not be Matrix's own name. Values in an old per-host file under that name override saved ones.
static NSString * const SETTINGS_SUITE = @"io.github.epicvoyage.matrixfixed";

static os_log_t fix_log;
static Class matrix_view_class;
static IMP orig_animate;
static IMP orig_load_sim;
static IMP orig_start;
static IMP orig_sheet;
static char LOADED_SETTINGS_KEY;

/** The Matrix methods this wrapper calls. */
@protocol matrix_view
- (NSUserDefaults *)defaults;
- (NSView *)renderView;
- (void)setRenderView:(NSView *)view;
- (void)load_prefs;
- (void)setupView;
- (NSTextField *)iTitle;
@end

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

/**
 * Replaces Matrix's -defaults, which asks ScreenSaverDefaults for a new object on every call.
 *
 * The suite lives in the screensaver's container, so the settings sheet and the running
 * screensaver share it. It has its own name, so settings saved under Matrix's name aren't read
 * and the first run starts from Matrix's defaults.
 *
 * @param self The Matrix view.
 * @param _cmd The selector.
 * @return NSUserDefaults The shared defaults for this wrapper.
 */
static id fix_defaults(id self, SEL _cmd)
{
	static NSUserDefaults *ret;
	static dispatch_once_t once;

	dispatch_once(&once, ^{
		ret = [[NSUserDefaults alloc] initWithSuiteName:SETTINGS_SUITE];
	});
	return ret;
}

/**
 * Replaces Matrix's -load_sim_prefs: runs the original, then notes which settings the view loaded.
 *
 * @param self The Matrix view.
 * @param _cmd The selector.
 * @return void
 */
static void fix_load_sim(id self, SEL _cmd)
{
	NSDictionary *saved = [[self defaults] persistentDomainForName:SETTINGS_SUITE];

	((void (*)(id, SEL))orig_load_sim)(self, _cmd);
	objc_setAssociatedObject(self, &LOADED_SETTINGS_KEY, saved, OBJC_ASSOCIATION_COPY_NONATOMIC);
	return;
}

/**
 * Wraps -startAnimation to load settings that were saved after the view was created.
 *
 * Matrix only reads its settings in init, and macOS can create a view long before it runs. This
 * rebuilds the render view the way init does, because loading a new cell size into a running
 * simulation skips Matrix's own resizing. A preview is left alone, since it shows unsaved changes.
 *
 * @param self The Matrix view.
 * @param _cmd The selector.
 * @return void
 */
static void fix_start(id self, SEL _cmd)
{
	id <matrix_view> view = self;
	NSDictionary *saved, *loaded;

	if (![(ScreenSaverView *)self isPreview]) {
		// Another process saves the settings, so ask for its latest values.
		[[view defaults] synchronize];
		saved = [[view defaults] persistentDomainForName:SETTINGS_SUITE];
		loaded = objc_getAssociatedObject(self, &LOADED_SETTINGS_KEY);
		if ((saved != loaded) && ![saved isEqual:loaded]) {
			[[view renderView] removeFromSuperview];
			[view setRenderView:nil];
			// This only builds a render view when the renderer changed.
			[view load_prefs];
			if ([view renderView] == nil) {
				[view setupView];
			}
			os_log(fix_log, "Reloaded settings that were saved after the view was created.");
		}
	}
	((void (*)(id, SEL))orig_start)(self, _cmd);
	return;
}

/**
 * Wraps -configureSheet to show this wrapper's version in place of Matrix's.
 *
 * @param self The Matrix view.
 * @param _cmd The selector.
 * @return NSWindow The Options window.
 */
static id fix_sheet(id self, SEL _cmd)
{
	id ret = ((id (*)(id, SEL))orig_sheet)(self, _cmd);
	NSString *version = [[NSBundle bundleForClass:NSClassFromString(@"MatrixFixed")]
		objectForInfoDictionaryKey:@"CFBundleShortVersionString"];

	if ((version != nil) && [self respondsToSelector:@selector(iTitle)]) {
		[(id <matrix_view>)self iTitle].stringValue = [NSString stringWithFormat:@"Matrix %@ (EpicVoyage Wrapper)", version];
	}
	return ret;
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
	// The settings fix doesn't depend on the scale fix, so install it first.
	m = class_getInstanceMethod(matrix_view_class, NSSelectorFromString(@"defaults"));
	if (m != NULL) {
		method_setImplementation(m, (IMP)fix_defaults);
	} else {
		os_log_error(fix_log, "Matrix has no -defaults, so its settings won't be saved.");
	}
	m = class_getInstanceMethod(matrix_view_class, NSSelectorFromString(@"load_sim_prefs"));
	if (m != NULL) {
		orig_load_sim = method_setImplementation(m, (IMP)fix_load_sim);
		// Matrix inherits -startAnimation, so this adds an override and leaves ScreenSaverView's alone.
		orig_start = class_getMethodImplementation(matrix_view_class, @selector(startAnimation));
		class_replaceMethod(matrix_view_class, @selector(startAnimation), (IMP)fix_start, "v@:");
	} else {
		os_log_error(fix_log, "Matrix has no -load_sim_prefs, so new settings may show up 1 run late.");
	}
	m = class_getInstanceMethod(matrix_view_class, @selector(configureSheet));
	if (m != NULL) {
		orig_sheet = method_setImplementation(m, (IMP)fix_sheet);
	}
	// Matrix implements -animateOneFrame itself, so this swaps its own method and not ScreenSaverView's.
	m = class_getInstanceMethod(matrix_view_class, @selector(animateOneFrame));
	if (m == NULL) {
		os_log_error(fix_log, "Matrix has no -animateOneFrame, so it will run without the fix.");
		return;
	}
	orig_animate = method_setImplementation(m, (IMP)fix_animate);
	os_log(fix_log, "Loaded Matrix from %{public}@ with the layer scale and settings fixes.", path);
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
