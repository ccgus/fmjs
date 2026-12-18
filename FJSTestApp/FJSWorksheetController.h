// A reusable JavaScript worksheet. Include this controller and the console sources
// and the worksheet and console nibs in a host app, then supply the app's runtime.
#import <Cocoa/Cocoa.h>
#import "FJSConsoleController.h"

NS_ASSUME_NONNULL_BEGIN

@class FJSWorksheetController;

@protocol FJSWorksheetControllerDelegate <NSObject>
@optional
// Called on the main thread after successful evaluation with a main entry point.
// Arguments are passed in array order. Return nil to skip main, or @[] for no arguments.
- (nullable NSArray *)mainArgumentsForWorksheetController:(FJSWorksheetController *)controller;
@end

@interface FJSWorksheetController : NSWindowController <NSTextViewDelegate, NSWindowDelegate>

@property (weak, nullable) id<FJSWorksheetControllerDelegate> worksheetDelegate;
@property (strong, readonly) FJSRuntime *runtime;
@property (strong, readonly) FJSConsoleController *consoleController;
@property (strong, readonly) NSTextView *textView;

// Installs the console's print and exception handlers on the supplied runtime.
+ (instancetype)worksheetControllerWithRuntime:(FJSRuntime *)runtime;
// Use this initializer when a console already handles the runtime's output.
- (instancetype)initWithRuntime:(FJSRuntime *)runtime consoleController:(FJSConsoleController *)consoleController;

- (IBAction)toggleLineComment:(nullable id)sender;
- (IBAction)goToLine:(nullable id)sender;
- (IBAction)openScript:(nullable id)sender;
- (IBAction)saveScript:(nullable id)sender;
- (IBAction)saveScriptAs:(nullable id)sender;
- (IBAction)runScript:(nullable id)sender;
- (IBAction)showConsole:(nullable id)sender;
- (void)popOutWindow;

@end

NS_ASSUME_NONNULL_END
