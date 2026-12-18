//
//  AppDelegate.m
//  FJSTestApp
//
//  Created by August Mueller on 9/17/18.
//  Copyright © 2018 Flying Meat Inc. All rights reserved.
//

#import "AppDelegate.h"
#import "FJSConsoleController.h"
#import "FJSWorksheetController.h"
#import <FMJS/FJS.h>

@interface AppDelegate ()

@property (weak) IBOutlet NSWindow *window;

@property (strong) FJSConsoleController *consoleController;
@property (strong) FJSRuntime *rt;
@property (strong) FJSWorksheetController *worksheetController;

@end


@implementation AppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)aNotification {
    // Insert code here to initialize your application
    
    _rt = [FJSRuntime new];
    _consoleController = [FJSConsoleController consoleControllerWithRuntime:_rt];
    
    [_consoleController appendToConsole:@"Hello World."];
    _worksheetController = [[FJSWorksheetController alloc] initWithRuntime:_rt consoleController:_consoleController];
    [_worksheetController popOutWindow];
    NSMenuItem *worksheetItem = [[NSMenuItem alloc] initWithTitle:@"JavaScript Worksheet" action:@selector(showWorksheet:) keyEquivalent:@""];
    [worksheetItem setTarget:self];
    [[NSApp windowsMenu] addItem:worksheetItem];
}


- (void)applicationWillTerminate:(NSNotification *)aNotification {
    // Insert code here to tear down your application
}

- (IBAction)showWorksheet:(id)sender {
    [_worksheetController popOutWindow];
}

- (IBAction)runScriptAction:(id)sender {
    
    FMAssert(_textView);
    
    [_rt evaluateScript:[_textView string]];
    
}

@end


