//
//  FJSConsoleEntryViewController.m
//  FJSTestApp
//
//  Created by August Mueller on 4/27/23.
//  Copyright © 2023 Flying Meat Inc. All rights reserved.
//

#import "FJSConsoleEntryViewController.h"

@interface FJSConsoleEntryViewController ()

@property (assign) CGFloat textHeight;
@property (assign) CGFloat textHeightWidth; // The width textHeight was calculated for.
@property (assign) CGFloat messageFieldInset; // How much narrower the message field is than our view.
@end

@implementation FJSConsoleEntryViewController

- (void)viewDidLoad {
    
    [super viewDidLoad];
    
    // The table view sets our frame. Without this, there's nothing to keep the view from collapsing.
    [[self view] setTranslatesAutoresizingMaskIntoConstraints:YES];
    
    _messageFieldInset = NSWidth([[self view] frame]) - NSWidth([_messageField frame]);
    
    if (_messageString) {
        [_messageField setStringValue:_messageString];
    }
    else {
        [_messageField setStringValue:@""];
    }
    
    [self setMessageType:_messageType];
}

- (void)setMessageType:(FJSConsoleEntryType)type {
    _messageType = type;
    
    [_topLine setHidden:_messageType != FJSConsoleEntryTypeInput];
    
    BOOL isDarkMode = [[[NSApp effectiveAppearance] name] isEqualToString:NSAppearanceNameDarkAqua];
    
    NSColor *textColor = [NSColor controlTextColor];
    NSColor *promptColor = [NSColor controlTextColor];
    NSString *prompt = @"➥";
    if (_messageType == FJSConsoleEntryTypeInput) {
        ;
    }
    else if (_messageType == FJSConsoleEntryTypeOutput) {
        textColor = isDarkMode ? [NSColor colorWithRed:0.584 green:0.506 blue:0.969 alpha:1.0] : [NSColor colorWithRed:0.086 green:0.016 blue:0.769 alpha:1.0];
        promptColor = [NSColor grayColor];
        prompt = @"❤";
    }
    else if (_messageType == FJSConsoleEntryTypeError) {
        textColor = [NSColor redColor];
        promptColor = [NSColor redColor];
        prompt = @"‽";
    }
    else if (_messageType == FJSConsoleEntryTypeInformative) {
        textColor = [NSColor blueColor];
        promptColor = [NSColor blueColor];
        prompt = @"ℹ";
    }
    else {
        NSAssert(NO, @"Unknown value in setMessageType: %ld", type);
    }
    
    [_ioIndicator setStringValue:prompt];
    [_ioIndicator setTextColor:promptColor];
    [_messageField setTextColor:textColor];
}

- (CGFloat)calculatedHeightForWidth:(CGFloat)width {
    
    if (_textHeight > 1 && fabs(_textHeightWidth - width) < 0.5) {
        return _textHeight;
    }
    
    _textHeightWidth = width;
    
    if (![_messageString length]) {
        _textHeight = 2;
        return _textHeight;
    }
    
    [self view]; // We need the message field to measure with, and it's not there until the view is loaded.
    
    CGFloat fieldWidth = MAX(width - _messageFieldInset, 1);
    
    _textHeight = ceil([[_messageField cell] cellSizeForBounds:NSMakeRect(0, 0, fieldWidth, CGFLOAT_MAX)].height);
    
    _textHeight += 6;
    
    return _textHeight;
}


@end

@implementation FJSConsoleEntryView

- (void)xdrawRect:(NSRect)dirtyRect {
    [[NSColor redColor] set];
    NSRectFill(dirtyRect);
}

@end


@implementation FJSColoredView

- (void)drawRect:(NSRect)dirtyRect {
    [_backgroundColor set];
    NSRectFill(dirtyRect);
}


@end
