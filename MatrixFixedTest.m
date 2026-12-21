/**
 * MatrixFixedTest: checks the wrapper's 3 fixes against the real Matrix.saver, outside System Settings.
 * Usage: ./test.sh
 */

#import <ScreenSaver/ScreenSaver.h>
#import <QuartzCore/QuartzCore.h>

static NSString * const SETTINGS_SUITE = @"io.github.epicvoyage.matrixfixed";
// Matrix has no accessors for these, so they're read from its simulation struct. The offsets are for Matrix 1.1.5.
static const size_t SIM_CELL_SIZE = 0x18;
static const size_t SIM_ROTATE = 0x30;

static Class saver_class;
static NSUserDefaults *settings;
static int failed = 0;

/** The Matrix methods this test calls. */
@protocol matrix_view
- (NSUserDefaults *)defaults;
- (NSView *)renderView;
- (NSTextField *)iTitle;
- (void)closeSheet_save:(id)sender;
@end

/** The render view's method for reading the simulation. */
@protocol matrix_render_view
- (const uint8_t *)sim;
@end

/** Stands in for a display. NSScreen can't be created by hand, and the wrapper only asks for its name. */
@interface test_screen : NSObject
@property (nonatomic, readonly) NSString *localizedName;
@end

@implementation test_screen

/**
 * Returns the name the wrapper logs.
 *
 * @return NSString The name.
 */
- (NSString *)localizedName
{
	return @"Test Display";
}

@end

/** A window with a screen and scale the test can set, so the results don't depend on the displays attached. */
@interface test_window : NSWindow
@property (nonatomic, strong) test_screen *display;
@property (nonatomic) CGFloat test_scale;
@end

@implementation test_window

/**
 * Returns the test's screen.
 *
 * @return NSScreen The screen, or nil for a window that isn't on one yet.
 */
- (NSScreen *)screen
{
	return (NSScreen *)self.display;
}

/**
 * Returns the test's scale. AppKit asks for it before the test sets one, and it can't be 0.
 *
 * @return CGFloat The scale.
 */
- (CGFloat)backingScaleFactor
{
	return (self.test_scale > 0) ? self.test_scale : 1;
}

@end

/**
 * Prints a result, and counts it if it failed.
 *
 * @param ok YES if the check passed.
 * @param name What was checked.
 * @return void
 */
static void check(BOOL ok, const char *name)
{
	printf("%s: %s\n", ok ? "ok" : "FAILED", name);
	if (!ok) {
		failed++;
	}
	return;
}

/**
 * Clears the saved settings and creates a view, which loads Matrix's defaults.
 *
 * @param preview YES for a System Settings preview, NO for a full-size view.
 * @return ScreenSaverView The view.
 */
static ScreenSaverView *fresh_view(BOOL preview)
{
	[settings removePersistentDomainForName:SETTINGS_SUITE];
	return [[saver_class alloc] initWithFrame:NSMakeRect(0, 0, 800, 600) isPreview:preview];
}

/**
 * Returns a view's current render view.
 *
 * @param view The Matrix view.
 * @return NSView The Metal or OpenGL view inside it.
 */
static NSView *render_view(ScreenSaverView *view)
{
	return [(id <matrix_view>)view renderView];
}

/**
 * Reads the cell size a view is running with.
 *
 * @param view The Matrix view.
 * @return int64_t The cell size, or -1 without a simulation.
 */
static int64_t cell_size(ScreenSaverView *view)
{
	int64_t ret = -1;
	const uint8_t *sim = [(id <matrix_render_view>)render_view(view) sim];

	if (sim != NULL) {
		memcpy(&ret, sim + SIM_CELL_SIZE, sizeof(ret));
	}
	return ret;
}

/**
 * Reads whether a view is running with rotation on.
 *
 * @param view The Matrix view.
 * @return BOOL YES if it rotates.
 */
static BOOL rotates(ScreenSaverView *view)
{
	const uint8_t *sim = [(id <matrix_render_view>)render_view(view) sim];

	return (sim != NULL) && (sim[SIM_ROTATE] != 0);
}

/**
 * Covers fix_defaults() and fix_sheet(): Options has to save to the wrapper's own suite and show its version.
 *
 * @return void
 */
static void test_options_save(void)
{
	ScreenSaverView *view = fresh_view(YES);
	NSString *version = [[NSBundle bundleForClass:saver_class] objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
	NSDictionary *saved;
	NSTextField *title;

	check([view configureSheet] != nil, "Options opens.");
	title = [(id <matrix_view>)view iTitle];
	check((version != nil) && [title.stringValue containsString:version], "Options shows the wrapper's version.");
	check(title.cell.cellSize.width <= title.frame.size.width, "The version fits in its field.");
	check([settings persistentDomainForName:SETTINGS_SUITE][@"CellSize"] == nil, "Nothing is saved before OK.");
	[(id <matrix_view>)view closeSheet_save:nil];
	saved = [settings persistentDomainForName:SETTINGS_SUITE];
	check(saved[@"CellSize"] != nil, "OK saves the settings.");
	return;
}

/**
 * Covers fix_start() and fix_load_sim(): a view has to pick up settings saved after it was created.
 *
 * @return void
 */
static void test_reload(void)
{
	ScreenSaverView *view = fresh_view(NO);
	NSView *render = render_view(view);
	int64_t want = (cell_size(view) == 8) ? 32 : 8;
	BOOL rotate = !rotates(view);

	[view startAnimation];
	check(render_view(view) == render, "Starting with unchanged settings keeps the render view.");
	[view stopAnimation];

	[settings setInteger:want forKey:@"CellSize"];
	[settings setBool:rotate forKey:@"Rotate"];
	check(cell_size(view) != want, "Saving alone doesn't change an existing view.");
	[view startAnimation];
	check(cell_size(view) == want, "Starting loads the new cell size.");
	check(rotates(view) == rotate, "Starting loads the new rotation.");
	check(view.subviews.count == 1, "The old render view is gone.");
	[view animateOneFrame];
	[view stopAnimation];

	render = render_view(view);
	[view startAnimation];
	check(render_view(view) == render, "A second start doesn't rebuild again.");
	[view stopAnimation];

	// Matrix builds the render view itself when the renderer changes, which is a separate path in fix_start().
	[settings setObject:@"OpenGL" forKey:@"Renderer"];
	[view startAnimation];
	check([render_view(view) isKindOfClass:NSClassFromString(@"org_indirect_screensaver_MatrixGLView")], "Starting loads the new renderer.");
	check(view.subviews.count == 1, "Changing the renderer leaves 1 render view.");
	[view stopAnimation];
	return;
}

/**
 * Covers fix_start(): a preview shows unsaved changes, so it must not reload.
 *
 * @return void
 */
static void test_preview(void)
{
	ScreenSaverView *view = fresh_view(YES);
	NSView *render = render_view(view);

	[settings setInteger:(cell_size(view) == 8) ? 32 : 8 forKey:@"CellSize"];
	[view startAnimation];
	check((render != nil) && (render_view(view) == render), "A preview isn't rebuilt.");
	[view stopAnimation];
	return;
}

/**
 * Covers fix_layer_scale() and fix_animate(): a layer scale of 0 is what caused the black screens.
 *
 * @return void
 */
static void test_layer_scale(void)
{
	ScreenSaverView *view = fresh_view(NO);
	test_window *w = [[test_window alloc] initWithContentRect:NSMakeRect(0, 0, 800, 600) styleMask:NSWindowStyleMaskBorderless
		backing:NSBackingStoreBuffered defer:YES];
	CALayer *layer;

	w.releasedWhenClosed = NO;
	[w.contentView addSubview:view];
	layer = render_view(view).layer;
	check(layer != nil, "The render view has a layer.");

	layer.contentsScale = 0;
	[view animateOneFrame];
	check(layer.contentsScale == 0, "A window without a screen is left for a later frame.");

	w.display = [[test_screen alloc] init];
	w.test_scale = 1;
	[view animateOneFrame];
	check(layer.contentsScale == 1, "Drawing a frame repairs the scale on a 1x display.");

	w.test_scale = 2;
	[view animateOneFrame];
	check(layer.contentsScale == 2, "Drawing a frame repairs the scale on a 2x display.");
	// AppKit would expect a real screen, so take the stand-in away before it looks.
	w.display = nil;
	return;
}

/**
 * Loads the wrapper and runs the tests.
 *
 * @param argc The number of arguments.
 * @param argv The path to MatrixFixed.saver.
 * @return int 0 if every check passed.
 */
int main(int argc, const char **argv)
{
	@autoreleasepool {
		ScreenSaverView *view;
		NSDictionary *before;

		if (argc != 2) {
			fprintf(stderr, "Usage: %s path/to/MatrixFixed.saver\n", argv[0]);
			return 2;
		}
		// Without this, a crash loses the results printed before it.
		setvbuf(stdout, NULL, _IOLBF, 0);
		[NSApplication sharedApplication];
		saver_class = [NSBundle bundleWithPath:@(argv[1])].principalClass;
		view = [[saver_class alloc] initWithFrame:NSZeroRect isPreview:YES];
		if (![view respondsToSelector:@selector(renderView)]) {
			fprintf(stderr, "%s didn't load, or it isn't handing out Matrix views.\n", argv[1]);
			return 2;
		}
		settings = [(id <matrix_view>)view defaults];

		// The screensaver's real settings live in its container, so this only touches a copy outside it. Put that back too.
		before = [settings persistentDomainForName:SETTINGS_SUITE];
		test_options_save();
		test_reload();
		test_preview();
		test_layer_scale();
		[settings removePersistentDomainForName:SETTINGS_SUITE];
		if (before != nil) {
			[settings setPersistentDomain:before forName:SETTINGS_SUITE];
		}
		[settings synchronize];
	}
	printf("%s\n", (failed == 0) ? "All checks passed." : "Some checks failed.");
	return (failed == 0) ? 0 : 1;
}
