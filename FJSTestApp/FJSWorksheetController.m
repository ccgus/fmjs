#import "FJSWorksheetController.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <QuartzCore/QuartzCore.h>
#import "FJSCocoaScriptPreprocessor.h"

/*
 
 THIS CLASS IS A VIBE CODED ABOMINATION.
 
 It’s meant to be something quick and dirty, and will change in the future (hopefully). Think of it as a sketch for something to come in the future.
 
 */


static NSString * const FJSWorksheetDraftKey = @"FJSWorksheetDraftContents";

// Core Animation renders this spinner independently of the app's main run loop.
@interface FJSWorksheetProgressIndicator : NSView
@property (strong) CAShapeLayer *spinnerLayer;
- (void)startAnimation:(nullable id)sender;
- (void)stopAnimation:(nullable id)sender;
@end

@implementation FJSWorksheetProgressIndicator

- (void)drawRect:(NSRect)dirtyRect {
    // The shape layer draws the indicator instead of NSProgressIndicator.
}

- (void)startAnimation:(nullable id)sender {
    [self setWantsLayer:YES];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (![self spinnerLayer]) {
        CAShapeLayer *shape = [CAShapeLayer layer];
        [shape setFillColor:NULL];
        [shape setLineWidth:2];
        [shape setLineCap:kCALineCapRound];
        [shape setStrokeStart:0.1];
        [shape setStrokeEnd:0.85];
        [[self layer] addSublayer:shape];
        [self setSpinnerLayer:shape];
    }
    CAShapeLayer *shape = [self spinnerLayer];
    [shape setFrame:[self bounds]];
    [shape setStrokeColor:[[NSColor secondaryLabelColor] CGColor]];
    CGPathRef path = CGPathCreateWithEllipseInRect(NSInsetRect([self bounds], 3, 3), NULL);
    [shape setPath:path];
    CGPathRelease(path);
    CABasicAnimation *rotation = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
    [rotation setFromValue:@0];
    [rotation setToValue:@(-2 * M_PI)];
    [rotation setDuration:0.8];
    [rotation setBeginTime:[shape convertTime:CACurrentMediaTime() fromLayer:nil]];
    [rotation setRepeatCount:FLT_MAX];
    [rotation setRemovedOnCompletion:NO];
    [shape addAnimation:rotation forKey:@"worksheetRotation"];
    [CATransaction commit];
    // Commit before synchronous script execution blocks the main run loop.
    [CATransaction flush];
}

- (void)stopAnimation:(nullable id)sender {
    [[self spinnerLayer] removeAnimationForKey:@"worksheetRotation"];
}

@end

@interface FJSWorksheetTextView : NSTextView
@end

@implementation FJSWorksheetTextView
- (NSRange)rangeForUserCompletion {
    NSRange selection = [self selectedRange];
    if (selection.length || [self hasMarkedText]) return NSMakeRange(NSNotFound, 0);
    NSString *source = [self string];
    NSCharacterSet *identifier = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_$"];
    NSUInteger start = selection.location;
    while (start && [identifier characterIsMember:[source characterAtIndex:start - 1]]) start--;
    return start == selection.location && (!start || [source characterAtIndex:start - 1] != '.') ? NSMakeRange(NSNotFound, 0) : NSMakeRange(start, selection.location - start);
}

- (NSArray<NSString *> *)completionsForPartialWordRange:(NSRange)range indexOfSelectedItem:(NSInteger *)index {
    return [(FJSWorksheetController *)[self delegate] textView:self completions:@[] forPartialWordRange:range indexOfSelectedItem:index];
}

- (void)cancelOperation:(id)sender {
    [self complete:sender];
}

- (BOOL)performKeyEquivalent:(NSEvent *)event {
    NSEventModifierFlags modifiers = [event modifierFlags] & NSEventModifierFlagDeviceIndependentFlagsMask;
    NSEventModifierFlags commandModifiers = modifiers & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagShift);
    if ([[self window] firstResponder] == self) {
        NSString *key = [event charactersIgnoringModifiers];
        if (commandModifiers == NSEventModifierFlagCommand && [key isEqualToString:@"l"]) {
            [(FJSWorksheetController *)[self delegate] goToLine:self];
            return YES;
        }
        if ((commandModifiers == NSEventModifierFlagCommand || commandModifiers == (NSEventModifierFlagCommand | NSEventModifierFlagOption)) && [key isEqualToString:@"f"]) {
            NSMenuItem *action = [[NSMenuItem alloc] init];
            [action setTag:(commandModifiers & NSEventModifierFlagOption) ? NSTextFinderActionShowReplaceInterface : NSTextFinderActionShowFindInterface];
            [self performTextFinderAction:action];
            return YES;
        }
        if (commandModifiers == NSEventModifierFlagCommand && [key isEqualToString:@"o"]) {
            [(FJSWorksheetController *)[self delegate] openScript:self];
            return YES;
        }
        if ((commandModifiers == NSEventModifierFlagCommand || commandModifiers == (NSEventModifierFlagCommand | NSEventModifierFlagShift)) && [[key lowercaseString] isEqualToString:@"s"]) {
            if (commandModifiers & NSEventModifierFlagShift) [(FJSWorksheetController *)[self delegate] saveScriptAs:self];
            else [(FJSWorksheetController *)[self delegate] saveScript:self];
            return YES;
        }
    }
    if ([[self window] firstResponder] == self &&
        (modifiers & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagShift)) == NSEventModifierFlagCommand &&
        [[event charactersIgnoringModifiers] isEqualToString:@"/"]) {
        [(FJSWorksheetController *)[self delegate] toggleLineComment:self];
        return YES;
    }
    return [super performKeyEquivalent:event];
}
@end

// The ruler shares the editor's layout manager so numbers follow its line geometry.
@interface FJSWorksheetLineNumberRuler : NSRulerView
@property (weak) NSTextView *editor;
@property (copy) NSArray<NSNumber *> *lineStarts;
- (instancetype)initWithTextView:(NSTextView *)editor;
- (void)updateLineNumbers;
@end

@implementation FJSWorksheetLineNumberRuler

- (instancetype)initWithTextView:(NSTextView *)editor {
    self = [super initWithScrollView:[editor enclosingScrollView] orientation:NSVerticalRuler];
    if (self) {
        [self setClipsToBounds:YES];
        [self setEditor:editor];
        [self setClientView:editor];
        NSClipView *clip = [[editor enclosingScrollView] contentView];
        [clip setPostsBoundsChangedNotifications:YES];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(editorDidScroll:) name:NSViewBoundsDidChangeNotification object:clip];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(editorDidChange:) name:NSTextDidChangeNotification object:editor];
        [self updateLineNumbers];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (BOOL)isFlipped {
    return YES;
}

- (BOOL)wantsDefaultClipping {
    return YES;
}

- (void)editorDidScroll:(NSNotification *)notification {
    [self setNeedsDisplay:YES];
}

- (void)editorDidChange:(NSNotification *)notification {
    [self updateLineNumbers];
}

- (void)updateLineNumbers {
    NSString *source = [[self editor] string];
    NSMutableArray<NSNumber *> *starts = [NSMutableArray arrayWithObject:@0];
    NSUInteger index = 0;
    while (index < [source length]) {
        NSRange line = [source lineRangeForRange:NSMakeRange(index, 0)];
        index = NSMaxRange(line);
        if (index < [source length] || (index == [source length] && [[NSCharacterSet newlineCharacterSet] characterIsMember:[source characterAtIndex:index - 1]])) {
            [starts addObject:@(index)];
        }
    }
    [self setLineStarts:starts];
    NSDictionary *attributes = @{NSFontAttributeName: [[self editor] font]};
    CGFloat width = [[NSString stringWithFormat:@"%lu", (unsigned long)[starts count]] sizeWithAttributes:attributes].width;
    [self setRuleThickness:MAX(40, ceil(width) + 20)];
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)rect {
    // Draw only the number gutter, without NSRulerView's measurement baseline
    // or marker guides, which can extend beyond the editor.
    [self drawHashMarksAndLabelsInRect:rect];
}

- (void)drawHashMarksAndLabelsInRect:(NSRect)rect {
    [[NSColor controlBackgroundColor] setFill];
    NSRectFill(NSIntersectionRect(rect, [self bounds]));
    NSTextView *editor = [self editor];
    NSLayoutManager *layout = [editor layoutManager];
    [layout ensureLayoutForTextContainer:[editor textContainer]];
    NSRect visible = [editor visibleRect];
    NSPoint origin = [editor textContainerOrigin];
    NSRect containerVisible = NSOffsetRect(visible, -origin.x, -origin.y);
    NSRange glyphs = [layout glyphRangeForBoundingRect:containerVisible inTextContainer:[editor textContainer]];
    NSRange characters = [layout characterRangeForGlyphRange:glyphs actualGlyphRange:NULL];
    NSDictionary *attributes = @{NSFontAttributeName: [editor font], NSForegroundColorAttributeName: [NSColor secondaryLabelColor]};
    
    // Find the first logical line intersecting the viewport.
    NSUInteger low = 0;
    NSUInteger high = [[self lineStarts] count];
    while (low + 1 < high) {
        NSUInteger middle = low + (high - low) / 2;
        if ([[self lineStarts][middle] unsignedIntegerValue] <= characters.location) {
            low = middle;
        }
        else {
            high = middle;
        }
    }
    for (NSUInteger line = low; line < [[self lineStarts] count]; line++) {
        NSUInteger character = [[self lineStarts][line] unsignedIntegerValue];
        NSRect fragment;
        if (character == [[editor string] length]) {
            fragment = [layout extraLineFragmentRect];
            if (NSIsEmptyRect(fragment)) {
                fragment = NSMakeRect(0, 0, 0, [layout defaultLineHeightForFont:[editor font]]);
            }
        }
        else {
            NSUInteger glyph = [layout glyphIndexForCharacterAtIndex:character];
            fragment = [layout lineFragmentRectForGlyphAtIndex:glyph effectiveRange:NULL];
        }
        NSPoint point = [self convertPoint:NSMakePoint(0, origin.y + NSMinY(fragment)) fromView:editor];
        if (point.y > NSMaxY([self bounds])) {
            break;
        }
        NSString *label = [NSString stringWithFormat:@"%lu", (unsigned long)line + 1];
        NSSize size = [label sizeWithAttributes:attributes];
        point.x = [self ruleThickness] - size.width - 10;
        point.y += (NSHeight(fragment) - size.height) / 2;
        [label drawAtPoint:point withAttributes:attributes];
    }
}

@end

@interface FJSWorksheetController ()
@property (weak) IBOutlet FJSWorksheetProgressIndicator *runSpinner;
@property (weak) IBOutlet NSButton *runButton;
@property (assign) BOOL runningScript;
@property (strong) NSTextField *syntaxErrorLabel;
@property (strong) NSURL *fileURL;
@property (strong, readwrite) FJSRuntime *runtime;
@property (strong, readwrite) FJSConsoleController *consoleController;
@property (strong, readwrite) IBOutlet NSTextView *textView;
@end

@implementation FJSWorksheetController

+ (instancetype)worksheetControllerWithRuntime:(FJSRuntime *)runtime {
    return [[self alloc] initWithRuntime:runtime consoleController:[FJSConsoleController consoleControllerWithRuntime:runtime]];
}

- (instancetype)initWithRuntime:(FJSRuntime *)runtime consoleController:(FJSConsoleController *)consoleController {
    self = [super initWithWindowNibName:@"FJSWorksheetController"];
    if (self) {
        _runtime = runtime;
        _consoleController = consoleController;
    }
    return self;
}

- (void)windowDidLoad {
    [super windowDidLoad];
    
    NSTextView *editor = [self textView];
    NSString *draft = [[NSUserDefaults standardUserDefaults] stringForKey:FJSWorksheetDraftKey];
    [[[editor textStorage] mutableString] setString:draft ? draft : @"print('Hello World.');"];
    [editor setRichText:NO];
    [editor setAllowsUndo:YES];
    [editor setUsesFindBar:YES];
    [editor setIncrementalSearchingEnabled:YES];
    [editor setAutomaticQuoteSubstitutionEnabled:NO];
    [editor setAutomaticDashSubstitutionEnabled:NO];
    [editor setAutomaticTextReplacementEnabled:NO];
    [editor setAutomaticSpellingCorrectionEnabled:NO];
    [editor setContinuousSpellCheckingEnabled:NO];
    [editor setFont:[NSFont userFixedPitchFontOfSize:13]];
    [editor setTextColor:[NSColor textColor]];
    [editor setBackgroundColor:[NSColor textBackgroundColor]];
    [editor setTextContainerInset:NSMakeSize(10, 10)];
    [editor setVerticallyResizable:YES];
    [editor setHorizontallyResizable:YES];
    [editor setMaxSize:NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX)];
    [[editor textContainer] setContainerSize:NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX)];
    [[editor textContainer] setWidthTracksTextView:NO];
    [editor setDelegate:self];
    
    
    NSScrollView *scroll = [editor enclosingScrollView];
    [scroll setVerticalRulerView:[[FJSWorksheetLineNumberRuler alloc] initWithTextView:editor]];
    [scroll setHasVerticalRuler:YES];
    [scroll setHasHorizontalRuler:NO];
    [scroll setRulersVisible:YES];
    [[self window] setDelegate:self];
    [[self window] setInitialFirstResponder:editor];
    [[self window] center];
    [self updateSyntaxHighlighting];
}

- (BOOL)textView:(NSTextView *)textView shouldChangeTextInRange:(NSRange)affectedCharRange replacementString:(NSString *)replacementString {
    if (textView != [self textView] || [textView hasMarkedText] || [replacementString length] != 1) {
        return YES;
    }
    if ([replacementString isEqualToString:@"*"] && affectedCharRange.location > 0 &&
        [[textView string] characterAtIndex:affectedCharRange.location - 1] == '/') {
        NSString *selected = [[textView string] substringWithRange:affectedCharRange];
        NSString *comment = [NSString stringWithFormat:@"*%@*/", selected];
        [textView insertText:comment replacementRange:affectedCharRange];
        [textView setSelectedRange:NSMakeRange(affectedCharRange.location + 1, affectedCharRange.length)];
        return NO;
    }
    // A quote following an odd number of backslashes is escaped.
    if ([replacementString isEqualToString:@"\""] || [replacementString isEqualToString:@"'"]) {
        NSUInteger backslashes = 0;
        NSUInteger index = affectedCharRange.location;
        while (index && [[textView string] characterAtIndex:index - 1] == '\\') {
            backslashes++;
            index--;
        }
        if (backslashes % 2) {
            return YES;
        }
    }
    if (!affectedCharRange.length && affectedCharRange.location < [[textView string] length] &&
        ([@[@"}", @"]", @")", @"\"", @"'"] containsObject:replacementString]) &&
        [[[textView string] substringWithRange:NSMakeRange(affectedCharRange.location, 1)] isEqualToString:replacementString]) {
        [textView setSelectedRange:NSMakeRange(affectedCharRange.location + 1, 0)];
        return NO;
    }
    NSDictionary *pairs = @{@"{": @"}", @"[": @"]", @"(": @")", @"\"": @"\"", @"'": @"'"};
    NSString *closing = pairs[replacementString];
    if (!closing) {
        return YES;
    }
    
    NSString *selected = [[textView string] substringWithRange:affectedCharRange];
    NSString *paired = [NSString stringWithFormat:@"%@%@%@", replacementString, selected, closing];
    // The longer replacement passes through this delegate without pairing again.
    [textView insertText:paired replacementRange:affectedCharRange];
    [textView setSelectedRange:NSMakeRange(affectedCharRange.location + 1, affectedCharRange.length)];
    return NO;
}

- (IBAction)toggleLineComment:(nullable id)sender {
    NSTextView *editor = [self textView];
    if (![editor isEditable] || [editor hasMarkedText] || [[editor selectedRanges] count] != 1) {
        return;
    }
    NSString *source = [editor string];
    NSRange selection = [editor selectedRange];
    NSRange touched = selection;
    if (touched.length) {
        touched.length--;
    }
    NSRange lines = [source lineRangeForRange:touched];
    NSMutableArray<NSValue *> *positions = [NSMutableArray array];
    BOOL allCommented = YES;
    NSUInteger index = lines.location;
    do {
        NSRange line = [source lineRangeForRange:NSMakeRange(index, 0)];
        NSUInteger position = index;
        while (position < NSMaxRange(line) && ([source characterAtIndex:position] == ' ' || [source characterAtIndex:position] == '\t')) {
            position++;
        }
        BOOL commented = position + 2 <= [source length] && [[source substringWithRange:NSMakeRange(position, 2)] isEqualToString:@"//"];
        [positions addObject:[NSValue valueWithRange:NSMakeRange(position, commented ? 2 : 0)]];
        allCommented &= commented;
        index = NSMaxRange(line);
    } while (index < NSMaxRange(lines));
    
    NSMutableString *replacement = [[source substringWithRange:lines] mutableCopy];
    NSUInteger start = selection.location;
    NSUInteger end = NSMaxRange(selection);
    for (NSValue *value in [positions reverseObjectEnumerator]) {
        NSRange edit = [value rangeValue];
        edit.length = allCommented ? 2 : 0;
        if (allCommented && NSMaxRange(edit) < [source length] && [source characterAtIndex:NSMaxRange(edit)] == ' ') {
            edit.length++;
        }
        NSString *prefix = allCommented ? @"" : @"// ";
        [replacement replaceCharactersInRange:NSMakeRange(edit.location - lines.location, edit.length) withString:prefix];
        if (edit.location <= start) {
            start = start - MIN(edit.length, start - edit.location) + [prefix length];
        }
        if (edit.location <= end) {
            end = end - MIN(edit.length, end - edit.location) + [prefix length];
        }
    }
    if ([editor shouldChangeTextInRange:lines replacementString:replacement]) {
        [[editor textStorage] replaceCharactersInRange:lines withString:replacement];
        [editor didChangeText];
        [editor setSelectedRange:NSMakeRange(start, end - start)];
    }
}

- (void)indentSelectedLines:(BOOL)unindent {
    NSTextView *editor = [self textView];
    NSString *source = [editor string];
    NSRange selection = [editor selectedRange];
    NSRange touched = selection;
    // A selection ending at the next line's start excludes that line.
    if (touched.length) {
        touched.length--;
    }
    NSRange lines = [source lineRangeForRange:touched];
    NSMutableString *replacement = [NSMutableString string];
    NSUInteger index = lines.location;
    NSInteger startDelta = 0;
    NSInteger endDelta = 0;
    do {
        NSRange line = [source lineRangeForRange:NSMakeRange(index, 0)];
        NSUInteger removed = 0;
        NSString *prefix = unindent ? @"" : @"    ";
        if (unindent && index < [source length]) {
            if ([source characterAtIndex:index] == '\t') {
                removed = 1;
            }
            else {
                while (removed < 4 && index + removed < NSMaxRange(line) && [source characterAtIndex:index + removed] == ' ') {
                    removed++;
                }
            }
        }
        [replacement appendString:prefix];
        [replacement appendString:[source substringWithRange:NSMakeRange(index + removed, NSMaxRange(line) - index - removed)]];
        if (index <= selection.location) {
            startDelta += (NSInteger)[prefix length] - (NSInteger)MIN(removed, selection.location - index);
        }
        if (index <= NSMaxRange(selection)) {
            endDelta += (NSInteger)[prefix length] - (NSInteger)MIN(removed, NSMaxRange(selection) - index);
        }
        index = NSMaxRange(line);
    } while (index < NSMaxRange(lines));
    
    if ([editor shouldChangeTextInRange:lines replacementString:replacement]) {
        [[editor textStorage] replaceCharactersInRange:lines withString:replacement];
        [editor didChangeText];
        NSUInteger start = (NSUInteger)((NSInteger)selection.location + startDelta);
        NSUInteger end = (NSUInteger)((NSInteger)NSMaxRange(selection) + endDelta);
        [editor setSelectedRange:NSMakeRange(start, end - start)];
    }
}

- (BOOL)textView:(NSTextView *)textView doCommandBySelector:(SEL)commandSelector {
    if (textView == [self textView] && ![textView hasMarkedText] && [[textView selectedRanges] count] == 1) {
        NSRange selection = [textView selectedRange];
        if (commandSelector == @selector(deleteBackward:) && !selection.length && selection.location > 0 && selection.location < [[textView string] length]) {
            NSRange pairRange = NSMakeRange(selection.location - 1, 2);
            NSString *pair = [[textView string] substringWithRange:pairRange];
            if ([@[@"{}", @"[]", @"()", @"\"\"", @"''"] containsObject:pair]) {
                [textView insertText:@"" replacementRange:pairRange];
                return YES;
            }
        }
        if (commandSelector == @selector(insertTab:) && !([textView selectedRange]).length) {
            [textView insertText:@"    " replacementRange:[textView selectedRange]];
            return YES;
        }
        if (commandSelector == @selector(insertBacktab:) || (commandSelector == @selector(insertTab:) && ([textView selectedRange]).length)) {
            [self indentSelectedLines:commandSelector == @selector(insertBacktab:)];
            return YES;
        }
    }
    if (textView != [self textView] || commandSelector != @selector(insertNewline:) || [textView hasMarkedText] || [[textView selectedRanges] count] != 1) {
        return NO;
    }
    
    NSString *source = [textView string];
    NSRange selection = [textView selectedRange];
    NSUInteger start = [source lineRangeForRange:NSMakeRange(selection.location, 0)].location;
    NSUInteger end = start;
    while (end < selection.location) {
        unichar character = [source characterAtIndex:end];
        if (character != ' ' && character != '\t') {
            break;
        }
        end++;
    }
    NSString *indentation = [source substringWithRange:NSMakeRange(start, end - start)];
    NSUInteger previous = selection.location;
    while (previous > start && ([source characterAtIndex:previous - 1] == ' ' || [source characterAtIndex:previous - 1] == '\t')) {
        previous--;
    }
    BOOL afterBrace = previous > start && [source characterAtIndex:previous - 1] == '{';
    NSString *newIndentation = afterBrace ? [indentation stringByAppendingString:@"    "] : indentation;
    NSMutableString *insertion = [[@"\n" stringByAppendingString:newIndentation] mutableCopy];
    NSUInteger cursor = selection.location + [insertion length];
    NSRange replacement = selection;
    if (afterBrace) {
        NSUInteger next = NSMaxRange(selection);
        while (next < [source length] && ([source characterAtIndex:next] == ' ' || [source characterAtIndex:next] == '\t')) {
            next++;
        }
        if (next < [source length] && [source characterAtIndex:next] == '}') {
            replacement.length = next - selection.location;
            [insertion appendFormat:@"\n%@", indentation];
        }
    }
    if (!afterBrace && ![indentation length]) {
        return NO;
    }
    [textView insertText:insertion replacementRange:replacement];
    [textView setSelectedRange:NSMakeRange(cursor, 0)];
    return YES;
}

- (void)textViewDidChangeSelection:(NSNotification *)notification {
    [self highlightMatchingDelimiter];
}

- (void)highlightMatchingDelimiter {
    NSTextView *editor = [self textView];
    NSString *source = [editor string];
    NSLayoutManager *layout = [editor layoutManager];
    [layout removeTemporaryAttribute:NSBackgroundColorAttributeName forCharacterRange:NSMakeRange(0, [source length])];
    NSRange selection = [editor selectedRange];
    if (selection.length || ![source length]) {
        return;
    }
    
    // Exclude lexical strings and comments before matching nested delimiters.
    static NSRegularExpression *ignoredTokens;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        ignoredTokens = [NSRegularExpression regularExpressionWithPattern:@"//[^\\r\\n]*|/\\*[\\s\\S]*?(?:\\*/|\\z)|\"(?:\\\\[\\s\\S]|[^\"\\\\\\r\\n])*(?:\"|(?=[\\r\\n])|\\z)|'(?:\\\\[\\s\\S]|[^'\\\\\\r\\n])*(?:'|(?=[\\r\\n])|\\z)|`(?:\\\\[\\s\\S]|[^`\\\\])*(?:`|\\z)" options:0 error:NULL];
    });
    NSMutableIndexSet *ignored = [NSMutableIndexSet indexSet];
    [ignoredTokens enumerateMatchesInString:source options:0 range:NSMakeRange(0, [source length]) usingBlock:^(NSTextCheckingResult *match, NSMatchingFlags flags, BOOL *stop) {
        [ignored addIndexesInRange:[match range]];
    }];
    NSString *openers = @"{[(";
    NSString *closers = @"}])";
    NSUInteger candidate = NSNotFound;
    // Prefer the character immediately before the cursor.
    for (NSNumber *position in @[@(selection.location ? selection.location - 1 : NSNotFound), @(selection.location)]) {
        NSUInteger index = [position unsignedIntegerValue];
        if (index < [source length] && ![ignored containsIndex:index]) {
            NSString *character = [source substringWithRange:NSMakeRange(index, 1)];
            if ([openers containsString:character] || [closers containsString:character]) {
                candidate = index;
                break;
            }
        }
    }
    if (candidate == NSNotFound) {
        return;
    }
    NSString *character = [source substringWithRange:NSMakeRange(candidate, 1)];
    BOOL forward = [openers containsString:character];
    NSMutableArray<NSString *> *stack = [NSMutableArray arrayWithObject:character];
    for (NSInteger index = (NSInteger)candidate + (forward ? 1 : -1); index >= 0 && index < (NSInteger)[source length]; index += forward ? 1 : -1) {
        if ([ignored containsIndex:(NSUInteger)index]) {
            continue;
        }
        NSString *token = [source substringWithRange:NSMakeRange((NSUInteger)index, 1)];
        NSString *pushTokens = forward ? openers : closers;
        NSString *popTokens = forward ? closers : openers;
        if ([pushTokens containsString:token]) {
            [stack addObject:token];
        }
        else if ([popTokens containsString:token]) {
            NSUInteger type = [popTokens rangeOfString:token].location;
            if (![[stack lastObject] isEqualToString:[pushTokens substringWithRange:NSMakeRange(type, 1)]]) {
                break;
            }
            [stack removeLastObject];
            if (![stack count]) {
                NSColor *color = [[NSColor controlAccentColor] colorWithAlphaComponent:0.25];
                [layout addTemporaryAttribute:NSBackgroundColorAttributeName value:color forCharacterRange:NSMakeRange(candidate, 1)];
                [layout addTemporaryAttribute:NSBackgroundColorAttributeName value:color forCharacterRange:NSMakeRange((NSUInteger)index, 1)];
                break;
            }
        }
    }
}

- (NSSet<NSString *> *)worksheetDeclaredNames {
    NSString *source = [[self textView] string];
    // Mask comments and literal contents while preserving source positions.
    NSRegularExpression *literals = [NSRegularExpression regularExpressionWithPattern:@"//[^\\r\\n]*|/\\*[\\s\\S]*?(?:\\*/|\\z)|\"(?:\\\\[\\s\\S]|[^\"\\\\])*(?:\"|\\z)|'(?:\\\\[\\s\\S]|[^'\\\\])*(?:'|\\z)|`(?:\\\\[\\s\\S]|[^`\\\\])*(?:`|\\z)" options:0 error:NULL];
    NSMutableString *code = [source mutableCopy];
    NSArray *literalMatches = [literals matchesInString:source options:0 range:NSMakeRange(0, [source length])];
    for (NSTextCheckingResult *match in [literalMatches reverseObjectEnumerator]) {
        [code replaceCharactersInRange:[match range] withString:[@"" stringByPaddingToLength:[match range].length withString:@" " startingAtIndex:0]];
    }
    NSUInteger cursor = [[self textView] selectedRange].location;
    NSMutableDictionary *root = [@{@"start": @0, @"end": @([code length] + 1), @"function": @YES} mutableCopy];
    NSMutableArray<NSMutableDictionary *> *scopes = [NSMutableArray arrayWithObject:root];
    NSMutableArray<NSMutableDictionary *> *stack = [NSMutableArray arrayWithObject:root];
    for (NSUInteger position = 0; position < [code length]; position++) {
        unichar character = [code characterAtIndex:position];
        if (character == '{') {
            NSMutableDictionary *scope = [@{@"start": @(position + 1), @"end": @([code length] + 1), @"function": @NO, @"parent": [stack lastObject]} mutableCopy];
            [scopes addObject:scope];
            [stack addObject:scope];
        }
        else if (character == '}' && [stack count] > 1) {
            [[stack lastObject] setObject:@(position) forKey:@"end"];
            [stack removeLastObject];
        }
    }
    NSMutableDictionary *(^scopeAt)(NSUInteger) = ^NSMutableDictionary *(NSUInteger position) {
        NSMutableDictionary *found = root;
        for (NSMutableDictionary *scope in scopes) {
            if ([scope[@"start"] unsignedIntegerValue] <= position && position <= [scope[@"end"] unsignedIntegerValue]) found = scope;
        }
        return found;
    };
    NSMutableArray<NSDictionary *> *bindings = [NSMutableArray array];
    NSRegularExpression *functions = [NSRegularExpression regularExpressionWithPattern:@"(?:function(?:\\s+([A-Za-z_$][A-Za-z0-9_$]*))?\\s*\\(([^()]*)\\)\\s*\\{)|(?:\\(([^()]*)\\)\\s*=>\\s*)|(?:([A-Za-z_$][A-Za-z0-9_$]*)\\s*=>\\s*)" options:0 error:NULL];
    NSRegularExpression *parameterName = [NSRegularExpression regularExpressionWithPattern:@"^\\s*(?:\\.\\.\\.)?([A-Za-z_$][A-Za-z0-9_$]*)" options:0 error:NULL];
    for (NSTextCheckingResult *match in [functions matchesInString:code options:0 range:NSMakeRange(0, [code length])]) {
        NSUInteger body = NSMaxRange([match range]);
        BOOL normal = [match rangeAtIndex:2].location != NSNotFound;
        if (normal) body--;
        NSMutableDictionary *scope = nil;
        if (body < [code length] && [code characterAtIndex:body] == '{') {
            scope = scopeAt(body + 1);
        }
        else {
            // Concise arrow bodies end at a delimiter outside nested expressions.
            NSUInteger end = body;
            NSInteger depth = 0;
            for (; end < [code length]; end++) {
                unichar c = [code characterAtIndex:end];
                if (depth == 0 && (c == ',' || c == ';' || c == '\n' || c == ')' || c == '}')) break;
                if (c == '(' || c == '[' || c == '{') depth++;
                if (c == ')' || c == ']' || c == '}') depth--;
            }
            scope = [@{@"start": @(body), @"end": @(end), @"parent": scopeAt([match range].location), @"function": @YES} mutableCopy];
            [scopes addObject:scope];
        }
        scope[@"function"] = @YES;
        for (NSUInteger group = 2; group <= 4; group++) {
            NSRange range = [match rangeAtIndex:group];
            if (range.location == NSNotFound) continue;
            for (NSString *parameter in [[code substringWithRange:range] componentsSeparatedByString:@","]) {
                NSTextCheckingResult *name = [parameterName firstMatchInString:parameter options:0 range:NSMakeRange(0, [parameter length])];
                if (name) [bindings addObject:@{@"name": [parameter substringWithRange:[name rangeAtIndex:1]], @"scope": scope, @"position": @0}];
            }
        }
    }
    NSRegularExpression *declarations = [NSRegularExpression regularExpressionWithPattern:@"(?<![A-Za-z0-9_$])(?:var|let|const|function|class)\\s+([A-Za-z_$][A-Za-z0-9_$]*)" options:0 error:NULL];
    for (NSTextCheckingResult *match in [declarations matchesInString:code options:0 range:NSMakeRange(0, [code length])]) {
        NSUInteger position = [match range].location;
        NSMutableDictionary *scope = scopeAt(position);
        NSString *declaration = [code substringWithRange:[match range]];
        BOOL hoisted = [declaration hasPrefix:@"var "] || [declaration hasPrefix:@"function "];
        if ([declaration hasPrefix:@"var"]) {
            while (![scope[@"function"] boolValue] && scope[@"parent"]) scope = scope[@"parent"];
        }
        [bindings addObject:@{@"name": [code substringWithRange:[match rangeAtIndex:1]], @"scope": scope, @"position": hoisted ? @0 : @(NSMaxRange([match rangeAtIndex:1]))}];
    }
    NSMutableSet<NSString *> *names = [NSMutableSet set];
    for (NSDictionary *binding in bindings) {
        NSDictionary *scope = binding[@"scope"];
        if ([scope[@"start"] unsignedIntegerValue] <= cursor && cursor <= [scope[@"end"] unsignedIntegerValue] && [binding[@"position"] unsignedIntegerValue] <= cursor) {
            [names addObject:binding[@"name"]];
        }
    }
    return names;
}

- (NSArray<NSString *> *)textView:(NSTextView *)textView completions:(NSArray<NSString *> *)words forPartialWordRange:(NSRange)charRange indexOfSelectedItem:(NSInteger *)index {
    if ([self runningScript]) return @[];
    NSString *prefix = [[textView string] substringWithRange:charRange];
    NSMutableSet<NSString *> *names = [NSMutableSet setWithArray:[@"async await break case catch class const continue debugger default delete do else export extends false finally for from function if import in instanceof let new null of return static super switch this throw true try typeof undefined var void while with yield Array ArrayBuffer Boolean Date Error Infinity JSON Map Math NaN Number Object Promise Proxy Reflect RegExp Set String Symbol console print require" componentsSeparatedByString:@" "]];
    NSString *source = [textView string];
    BOOL memberCompletion = charRange.location > 0 && [source characterAtIndex:charRange.location - 1] == '.';
    NSString *path = nil;
    if (memberCompletion) {
        NSUInteger end = charRange.location - 1;
        NSUInteger start = end;
        // Only resolve identifier paths, never calls or arbitrary worksheet code.
        NSCharacterSet *pathCharacters = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_$."];
        while (start && [pathCharacters characterIsMember:[source characterAtIndex:start - 1]]) start--;
        path = [source substringWithRange:NSMakeRange(start, end - start)];
        [names removeAllObjects];
    }
    if (!memberCompletion) {
        [names unionSet:[self worksheetDeclaredNames]];
    }
    [[self runtime] dispatchOnQueue:^{
        JSContextRef context = [[self runtime] contextRef];
        if (memberCompletion) {
            // Inspect data descriptors so completion does not invoke getters.
            NSString *helper = @"(function(path) { var object = globalThis; var parts = path.split('.'); for (var i = 0; i < parts.length; i++) { if (!/^[A-Za-z_$][A-Za-z0-9_$]*$/.test(parts[i])) return []; var owner = object, d; while (owner != null && !(d = Object.getOwnPropertyDescriptor(Object(owner), parts[i]))) owner = Object.getPrototypeOf(Object(owner)); if (!d || !('value' in d)) return []; object = d.value; } var names = [], seen = new Set(); while (object != null) { var keys = Object.getOwnPropertyNames(Object(object)); for (var k of keys) if (!seen.has(k)) { seen.add(k); names.push(k); } object = Object.getPrototypeOf(Object(object)); } return names; })";
            JSStringRef script = JSStringCreateWithCFString((__bridge CFStringRef)helper);
            JSValueRef exception = NULL;
            JSValueRef function = JSEvaluateScript(context, script, NULL, NULL, 1, &exception);
            JSStringRelease(script);
            if (exception || !function) return;
            JSStringRef pathString = JSStringCreateWithCFString((__bridge CFStringRef)path);
            JSValueRef argument = JSValueMakeString(context, pathString);
            JSStringRelease(pathString);
            JSValueRef result = JSObjectCallAsFunction(context, JSValueToObject(context, function, NULL), JSContextGetGlobalObject(context), 1, &argument, &exception);
            if (!exception && result) {
                JSContext *wrapper = [JSContext contextWithJSGlobalContextRef:(JSGlobalContextRef)context];
                NSArray *properties = [[JSValue valueWithJSValueRef:result inContext:wrapper] toArray];
                [names addObjectsFromArray:properties ? properties : @[]];
            }
            return;
        }
        JSPropertyNameArrayRef properties = JSObjectCopyPropertyNames(context, JSContextGetGlobalObject(context));
        for (size_t property = 0; property < JSPropertyNameArrayGetCount(properties); property++) {
            JSStringRef name = JSPropertyNameArrayGetNameAtIndex(properties, property);
            NSString *string = CFBridgingRelease(JSStringCopyCFString(kCFAllocatorDefault, name));
            [names addObject:string];
        }
        JSPropertyNameArrayRelease(properties);
    }];
    NSMutableArray<NSString *> *matches = [NSMutableArray array];
    for (NSString *name in names) {
        if ((![prefix length] || [name hasPrefix:prefix]) && ![name isEqualToString:prefix]) {
            [matches addObject:name];
        }
    }
    [matches sortUsingSelector:@selector(compare:)];
    if (index) *index = -1;
    return matches;
}

- (void)offerCompletion {
    if ([self runningScript]) return;
    NSTextView *editor = [self textView];
    NSRange selection = [editor selectedRange];
    if ([[self window] firstResponder] != editor || selection.length || [editor hasMarkedText] || !selection.location) return;
    NSString *source = [editor string];
    NSCharacterSet *identifier = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_$"];
    NSUInteger start = selection.location;
    while (start && [identifier characterIsMember:[source characterAtIndex:start - 1]]) start--;
    BOOL afterDot = start > 0 && [source characterAtIndex:start - 1] == '.';
    if (!afterDot && selection.location - start < 2) return;
    // Syntax highlighting already identifies strings and comments; avoid offering
    // code completions within either kind of token.
    NSColor *color = [[editor layoutManager] temporaryAttribute:NSForegroundColorAttributeName atCharacterIndex:selection.location - 1 effectiveRange:NULL];
    if ([color isEqual:[NSColor systemRedColor]] || [color isEqual:[NSColor secondaryLabelColor]]) return;
    [editor complete:nil];
}

- (void)textDidChange:(NSNotification *)notification {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(offerCompletion) object:nil];
    [self performSelector:@selector(offerCompletion) withObject:nil afterDelay:0.4];
    [self saveWorksheetDraft];
    [[self window] setDocumentEdited:YES];
    [self updateSyntaxHighlighting];
}

- (void)updateSyntaxHighlighting {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(checkSyntax) object:nil];
    [self clearSyntaxError];
    [self performSelector:@selector(checkSyntax) withObject:nil afterDelay:0.3];
    [self highlightMatchingDelimiter];
    // Temporary layout attributes leave source text, selection, and undo untouched.
    NSString *source = [[self textView] string];
    NSLayoutManager *layout = [[self textView] layoutManager];
    [layout removeTemporaryAttribute:NSForegroundColorAttributeName forCharacterRange:NSMakeRange(0, [source length])];
    
    static NSRegularExpression *tokens;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *pattern = @"(?<comment>//[^\\r\\n]*|/\\*[\\s\\S]*?(?:\\*/|\\z))|(?<string>\"(?:\\\\[\\s\\S]|[^\"\\\\\\r\\n])*(?:\"|(?=[\\r\\n])|\\z)|'(?:\\\\[\\s\\S]|[^'\\\\\\r\\n])*(?:'|(?=[\\r\\n])|\\z)|`(?:\\\\[\\s\\S]|[^`\\\\])*(?:`|\\z))|(?<![$\\p{L}\\p{N}_])(?:async|await|break|case|catch|class|const|continue|debugger|default|delete|do|else|export|extends|false|finally|for|from|function|get|if|import|in|instanceof|let|new|null|of|return|set|static|super|switch|this|throw|true|try|typeof|undefined|var|void|while|with|yield)(?![$\\p{L}\\p{N}_])";
        tokens = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:NULL];
    });
    [tokens enumerateMatchesInString:source options:0 range:NSMakeRange(0, [source length]) usingBlock:^(NSTextCheckingResult *match, NSMatchingFlags flags, BOOL *stop) {
        NSColor *color = [NSColor systemPurpleColor];
        if ([match rangeWithName:@"comment"].location != NSNotFound) {
            color = [NSColor secondaryLabelColor];
        }
        else if ([match rangeWithName:@"string"].location != NSNotFound) {
            color = [NSColor systemRedColor];
        }
        [layout addTemporaryAttribute:NSForegroundColorAttributeName value:color forCharacterRange:[match range]];
    }];
}

- (void)clearSyntaxError {
    NSLayoutManager *layout = [[self textView] layoutManager];
    NSRange all = NSMakeRange(0, [[[self textView] string] length]);
    [layout removeTemporaryAttribute:NSUnderlineStyleAttributeName forCharacterRange:all];
    [layout removeTemporaryAttribute:NSUnderlineColorAttributeName forCharacterRange:all];
    [layout removeTemporaryAttribute:NSToolTipAttributeName forCharacterRange:all];
    [[self syntaxErrorLabel] removeFromSuperview];
    [self setSyntaxErrorLabel:nil];
}

- (void)checkSyntax {
    [self clearSyntaxError];
    NSString *source = [[self textView] string];
    if (![source length]) return;
    NSString *prepared = nil;
    @try {
        prepared = [FJSCocoaScriptPreprocessor preprocessCode:source];
    }
    @catch (NSException *exception) {
        return;
    }
    // Use an isolated context: validation must never execute worksheet code or
    // invoke the connected runtime's exception handler.
    JSContext *context = [[JSContext alloc] init];
    JSStringRef script = JSStringCreateWithCFString((__bridge CFStringRef)prepared);
    JSValueRef exception = NULL;
    BOOL valid = JSCheckScriptSyntax([context JSGlobalContextRef], script, NULL, 1, &exception);
    JSStringRelease(script);
    if (valid || !exception) return;
    JSValue *error = [JSValue valueWithJSValueRef:exception inContext:context];
    NSInteger lineNumber = [[error valueForProperty:@"line"] toInt32];
    NSString *message = [[error valueForProperty:@"message"] toString];
    NSUInteger start = 0;
    for (NSInteger line = 1; line < MAX(1, lineNumber) && start < [source length]; line++) {
        start = NSMaxRange([source lineRangeForRange:NSMakeRange(start, 0)]);
    }
    NSRange line = [source lineRangeForRange:NSMakeRange(start, 0)];
    NSTextView *editor = [self textView];
    NSLayoutManager *layout = [editor layoutManager];
    if (line.length) {
        [layout addTemporaryAttribute:NSUnderlineStyleAttributeName value:@(NSUnderlineStyleSingle | NSUnderlinePatternDot) forCharacterRange:line];
        [layout addTemporaryAttribute:NSUnderlineColorAttributeName value:[NSColor systemRedColor] forCharacterRange:line];
        [layout addTemporaryAttribute:NSToolTipAttributeName value:message forCharacterRange:line];
    }
    [layout ensureLayoutForTextContainer:[editor textContainer]];
    NSRect fragment = [layout extraLineFragmentRect];
    if (start < [source length]) {
        NSUInteger glyph = [layout glyphIndexForCharacterAtIndex:start];
        fragment = [layout lineFragmentUsedRectForGlyphAtIndex:glyph effectiveRange:NULL];
    }
    NSPoint origin = [editor textContainerOrigin];
    NSTextField *label = [NSTextField labelWithString:[NSString stringWithFormat:@"⚠ %@", message]];
    [label setFont:[NSFont systemFontOfSize:12]];
    [label setTextColor:[NSColor systemRedColor]];
    [label setToolTip:message];
    [label sizeToFit];
    [label setFrameOrigin:NSMakePoint(origin.x + NSMaxX(fragment) + 16, origin.y + NSMinY(fragment))];
    [editor addSubview:label];
    [self setSyntaxErrorLabel:label];
}

- (IBAction)goToLine:(nullable id)sender {
    NSTextView *editor = [self textView];
    NSString *source = [editor string];
    NSMutableArray<NSNumber *> *starts = [NSMutableArray arrayWithObject:@0];
    NSUInteger index = 0;
    while (index < [source length]) {
        index = NSMaxRange([source lineRangeForRange:NSMakeRange(index, 0)]);
        if (index < [source length] || [[NSCharacterSet newlineCharacterSet] characterIsMember:[source characterAtIndex:index - 1]]) {
            [starts addObject:@(index)];
        }
    }
    NSAlert *alert = [[NSAlert alloc] init];
    [alert setMessageText:@"Go to Line"];
    [alert setInformativeText:[NSString stringWithFormat:@"Enter a line number from 1 to %lu.", (unsigned long)[starts count]]];
    [alert addButtonWithTitle:@"Go"];
    [alert addButtonWithTitle:@"Cancel"];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 260, 24)];
    [field setAccessibilityLabel:@"Line number"];
    NSUInteger current = 0;
    for (NSNumber *start in starts) {
        if ([start unsignedIntegerValue] > [editor selectedRange].location) break;
        current++;
    }
    [field setStringValue:[NSString stringWithFormat:@"%lu", (unsigned long)current]];
    [alert setAccessoryView:field];
    [[alert window] setInitialFirstResponder:field];
    [alert beginSheetModalForWindow:[self window] completionHandler:^(NSModalResponse response) {
        if (response != NSAlertFirstButtonReturn) return;
        NSString *input = [[field stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSScanner *scanner = [NSScanner scannerWithString:input];
        NSInteger line = 0;
        if (![scanner scanInteger:&line] || ![scanner isAtEnd] || line < 1 || (NSUInteger)line > [starts count]) {
            NSBeep();
            [self goToLine:sender];
            return;
        }
        NSRange target = NSMakeRange([starts[(NSUInteger)line - 1] unsignedIntegerValue], 0);
        [editor setSelectedRange:target];
        [editor scrollRangeToVisible:target];
        [[self window] makeFirstResponder:editor];
    }];
    [field selectText:nil];
}

- (void)saveWorksheetDraft {
    [[NSUserDefaults standardUserDefaults] setObject:[[self textView] string] forKey:FJSWorksheetDraftKey];
}

- (void)saveToURL:(NSURL *)url completion:(void (^)(BOOL))completion {
    NSError *error = nil;
    if (![[[self textView] string] writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:&error]) {
        [NSApp presentError:error];
        completion(NO);
        return;
    }
    [self setFileURL:url];
    [[self window] setRepresentedURL:url];
    [[self window] setTitle:[url lastPathComponent]];
    [[self window] setDocumentEdited:NO];
    completion(YES);
}

- (void)saveWithPanel:(BOOL)showPanel completion:(void (^)(BOOL))completion {
    if ([self fileURL] && !showPanel) {
        [self saveToURL:[self fileURL] completion:completion];
        return;
    }
    NSSavePanel *panel = [NSSavePanel savePanel];
    [panel setAllowedContentTypes:@[[UTType typeWithFilenameExtension:@"js"]]];
    [panel setNameFieldStringValue:[self fileURL] ? [[self fileURL] lastPathComponent] : @"Untitled.js"];
    [panel beginSheetModalForWindow:[self window] completionHandler:^(NSModalResponse response) {
        if (response == NSModalResponseOK) {
            [self saveToURL:[panel URL] completion:completion];
        }
        else {
            completion(NO);
        }
    }];
}

- (void)confirmDiscardWithCompletion:(void (^)(BOOL))completion {
    if (![[self window] isDocumentEdited]) {
        completion(YES);
        return;
    }
    NSAlert *alert = [[NSAlert alloc] init];
    [alert setMessageText:@"Save changes to the worksheet?"];
    [alert addButtonWithTitle:@"Save"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert addButtonWithTitle:@"Don't Save"];
    [alert beginSheetModalForWindow:[self window] completionHandler:^(NSModalResponse response) {
        if (response == NSAlertFirstButtonReturn) {
            [self saveWithPanel:NO completion:completion];
        }
        else {
            completion(response == NSAlertThirdButtonReturn);
        }
    }];
}

- (IBAction)openScript:(nullable id)sender {
    [self confirmDiscardWithCompletion:^(BOOL proceed) {
        if (!proceed) return;
        NSOpenPanel *panel = [NSOpenPanel openPanel];
        [panel setAllowedContentTypes:@[[UTType typeWithFilenameExtension:@"js"],
                                       [UTType typeWithFilenameExtension:@"mjs"],
                                       [UTType typeWithFilenameExtension:@"cjs"]]];
        [panel setAllowsMultipleSelection:NO];
        [panel setCanChooseDirectories:NO];
        [panel beginSheetModalForWindow:[self window] completionHandler:^(NSModalResponse response) {
            if (response != NSModalResponseOK) return;
            NSError *error = nil;
            NSString *source = [NSString stringWithContentsOfURL:[panel URL] encoding:NSUTF8StringEncoding error:&error];
            if (!source) {
                [NSApp presentError:error];
                return;
            }
            [[self textView] setString:source];
            [self saveWorksheetDraft];
            [[[self textView] undoManager] removeAllActions];
            [[self textView] setSelectedRange:NSMakeRange(0, 0)];
            [self updateSyntaxHighlighting];
            [(FJSWorksheetLineNumberRuler *)[[[self textView] enclosingScrollView] verticalRulerView] updateLineNumbers];
            [self setFileURL:[panel URL]];
            [[self window] setRepresentedURL:[panel URL]];
            [[self window] setTitle:[[panel URL] lastPathComponent]];
            [[self window] setDocumentEdited:NO];
        }];
    }];
}

- (IBAction)saveScript:(nullable id)sender {
    [self saveWithPanel:NO completion:^(BOOL saved) {}];
}

- (IBAction)saveScriptAs:(nullable id)sender {
    [self saveWithPanel:YES completion:^(BOOL saved) {}];
}

- (BOOL)windowShouldClose:(NSWindow *)sender {
    if (![sender isDocumentEdited]) return YES;
    [self confirmDiscardWithCompletion:^(BOOL proceed) {
        if (proceed) {
            [sender setDocumentEdited:NO];
            [sender close];
        }
    }];
    return NO;
}

- (IBAction)runScript:(nullable id)sender {
    [self window];
    NSRange selection = [[self textView] selectedRange];
    NSString *source = selection.length ? [[[self textView] string] substringWithRange:selection] : [[[self textView] string] copy];
    if (![source length]) {
        return;
    }
    
    NSRegularExpression *entryPoint = [NSRegularExpression regularExpressionWithPattern:@"(?m)^\\s*function\\s+main\\s*\\(" options:0 error:NULL];
    BOOL hasEntryPoint = !selection.length && [entryPoint firstMatchInString:source options:0 range:NSMakeRange(0, [source length])] != nil;
    if ([self runningScript]) return;
    [self setRunningScript:YES];
    [[self runButton] setEnabled:NO];
    [[[self window] contentView] layoutSubtreeIfNeeded];
    [[self runSpinner] setHidden:NO];
    [[self runSpinner] startAnimation:nil];
    [[self runSpinner] displayIfNeeded];
    __block NSString *output = nil;
    @try {
        __block BOOL evaluationFailed = NO;
        void (^previousHandler)(FJSRuntime *, NSException *) = [[self runtime] exceptionHandler];
        [[self runtime] setExceptionHandler:^(FJSRuntime *runtime, NSException *exception) {
            evaluationFailed = YES;
            if (previousHandler) {
                previousHandler(runtime, exception);
            }
            else {
                NSLog(@"Unhandled exception in FJSRuntime! Please assign an exception handler");
                NSLog(@"%@", exception);
            }
        }];
        FJSValue *value = nil;
        @try {
            value = [[self runtime] evaluateScript:source];
        }
        @finally {
            [[self runtime] setExceptionHandler:previousHandler];
        }
        NSArray *arguments = nil;
        id<FJSWorksheetControllerDelegate> delegate = [self worksheetDelegate];
        if (!evaluationFailed && value && hasEntryPoint && [delegate respondsToSelector:@selector(mainArgumentsForWorksheetController:)]) {
            arguments = [delegate mainArgumentsForWorksheetController:self];
        }
        __block BOOL callable = NO;
        if (!evaluationFailed && [arguments isKindOfClass:[NSArray class]]) {
            [[self runtime] dispatchOnQueue:^{
                callable = [[[self runtime] objectForKeyedSubscript:@"main"] isJSFunction];
            }];
        }
        if (callable) {
            value = [[self runtime] callFunctionNamed:@"main" withArguments:arguments];
        }
        [[self runtime] dispatchOnQueue:^{
            if (value && ![value isNull] && ![value isUndefined]) {
                output = [NSString stringWithFormat:@"%@", [value toObject]];
            }
        }];
    }
    @catch (NSException *exception) {
        output = [NSString stringWithFormat:@"%@: %@", [exception name], [exception reason]];
    }
    @finally {
        [self setRunningScript:NO];
        [[self runSpinner] stopAnimation:nil];
        [[self runSpinner] setHidden:YES];
        [[self runButton] setEnabled:YES];
    }
    if (output) {
        [[self consoleController] appendToConsole:output];
    }
}

- (IBAction)showConsole:(nullable id)sender {
    [[self consoleController] showWindow:sender];
}

- (void)popOutWindow {
    [self showWindow:nil];
    [[self window] makeKeyAndOrderFront:nil];
    [[self window] makeFirstResponder:[self textView]];
}

@end
