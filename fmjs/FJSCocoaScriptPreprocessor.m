//
//  FJSCocoaScriptPreProcessor.m
//  FMJS
//
//  Created by August Mueller on 4/29/20.
//  Copyright © 2020 Flying Meat Inc. All rights reserved.
//

#import "FJSCocoaScriptPreprocessor.h"
#import "TDConglomerate.h"

@implementation FJSCocoaScriptPreprocessor

// Strings, templates, regular expressions, and comments can have just about anything in them, including things that look like Objective-C.
// So before looking for any of that, the literals are swapped out for a string with a number in it, and put back when we're done.
#define FJSLiteralMarker 0xE000 // From the private use area, which isn't something that can be in a script outside of a literal.

static BOOL FJSIsIdentifierCharacter(unichar c) {
    return c == '_' || c == '$' || c > 127 || isalnum(c);
}

static BOOL FJSIsNewline(unichar c) {
    return c == '\n' || c == '\r';
}

// These two return where the literal which starts at idx ends, or NSNotFound if it doesn't.
static NSUInteger FJSEndOfString(const unichar *chars, NSUInteger length, NSUInteger idx) {
    
    unichar quote = chars[idx++];
    
    while (idx < length) {
        if (chars[idx] == '\\') {
            idx += (idx + 2 < length && chars[idx + 1] == '\r' && chars[idx + 2] == '\n') ? 3 : 2;
            continue;
        }
        
        if (chars[idx] == quote) {
            return idx + 1;
        }
        
        if (FJSIsNewline(chars[idx])) {
            break;
        }
        
        idx++;
    }
    
    return NSNotFound;
}

static NSUInteger FJSEndOfRegularExpression(const unichar *chars, NSUInteger length, NSUInteger idx) {
    
    BOOL inCharacterClass = NO;
    idx++;
    
    while (idx < length && !FJSIsNewline(chars[idx])) {
        
        if (chars[idx] == '\\') {
            idx++;
            if (idx < length && FJSIsNewline(chars[idx])) {
                break;
            }
        }
        else if (chars[idx] == '[') {
            inCharacterClass = YES;
        }
        else if (chars[idx] == ']') {
            inCharacterClass = NO;
        }
        else if (chars[idx] == '/' && !inCharacterClass) {
            idx++;
            while (idx < length && FJSIsIdentifierCharacter(chars[idx])) { // The flags.
                idx++;
            }
            return idx;
        }
        
        idx++;
    }
    
    return NSNotFound;
}

+ (NSString*)placeholderForLiteral:(NSString*)literal inLiterals:(NSMutableArray<NSString*> *)literals {
    [literals addObject:literal];
    return [NSString stringWithFormat:@"\"%C%lu%C\"", (unichar)FJSLiteralMarker, (unsigned long)[literals count] - 1, (unichar)FJSLiteralMarker];
}

+ (NSString*)restoreLiterals:(NSArray<NSString*> *)literals inString:(NSString*)sourceString {
    
    NSString *start           = [NSString stringWithFormat:@"\"%C", (unichar)FJSLiteralMarker];
    NSString *end             = [NSString stringWithFormat:@"%C\"", (unichar)FJSLiteralMarker];
    NSMutableString *ret      = [NSMutableString string];
    NSArray<NSString*> *parts = [sourceString componentsSeparatedByString:start];
    
    [ret appendString:[parts firstObject]];
    
    for (NSUInteger i = 1; i < [parts count]; i++) {
        
        NSString *part     = parts[i];
        NSRange endRange   = [part rangeOfString:end options:NSLiteralSearch];
        NSUInteger literal = endRange.location == NSNotFound ? NSNotFound : (NSUInteger)[[part substringToIndex:endRange.location] integerValue];
        
        if (literal >= [literals count]) { // Not one of ours.
            [ret appendString:start];
            [ret appendString:part];
            continue;
        }
        
        [ret appendString:literals[literal]];
        [ret appendString:[part substringFromIndex:NSMaxRange(endRange)]];
    }
    
    return ret;
}

// """This is a "multiline" string"""
+ (NSString*)javaScriptStringFromMultilineString:(NSString*)contents {
    
    NSMutableString *ret = [NSMutableString stringWithString:@"\""];
    NSUInteger length    = [contents length];
    
    for (NSUInteger i = 0; i < length; i++) {
        
        unichar c      = [contents characterAtIndex:i];
        BOOL isEscaped = c == '\\' && i + 1 < length;
        
        if (isEscaped && !FJSIsNewline([contents characterAtIndex:i + 1])) {
            [ret appendString:[contents substringWithRange:NSMakeRange(i, 2)]];
            i++;
        }
        else if (isEscaped) {
            // A backslash at the end of the line means that the line isn't really over.
            i++;
            if ([contents characterAtIndex:i] == '\r' && i + 1 < length && [contents characterAtIndex:i + 1] == '\n') {
                i++;
            }
        }
        else if (FJSIsNewline(c)) {
            [ret appendString:@"\\n"];
            if (c == '\r' && i + 1 < length && [contents characterAtIndex:i + 1] == '\n') {
                i++;
            }
        }
        else if (c == '"') {
            [ret appendString:@"\\\""];
        }
        else {
            [ret appendString:[contents substringWithRange:NSMakeRange(i, 1)]];
        }
    }
    
    [ret appendString:@"\""];
    
    return ret;
}

// idx is at the opening `, and is moved past the closing one. Returns nil if there isn't a closing one.
+ (NSString*)processTemplateInCharacters:(const unichar *)chars length:(NSUInteger)length index:(NSUInteger*)idx {
    
    NSMutableString *ret = [NSMutableString stringWithString:@"`"];
    NSUInteger i         = *idx + 1;
    NSUInteger textStart = i;
    
    while (i < length) {
        
        if (chars[i] == '\\') {
            i += 2;
        }
        else if (chars[i] == '`') {
            [ret appendString:[NSString stringWithCharacters:chars + textStart length:i + 1 - textStart]];
            *idx = i + 1;
            return ret;
        }
        else if (chars[i] == '$' && i + 1 < length && chars[i + 1] == '{') {
            
            i += 2;
            [ret appendString:[NSString stringWithCharacters:chars + textStart length:i - textStart]];
            
            // This is code again.
            NSMutableArray *literals = [NSMutableArray array];
            NSString *code = [self replaceLiteralsInCharacters:chars length:length index:&i isInTemplate:YES literals:literals];
            code = [self preprocessForObjCMessagesToJS:[self preprocessForObjCStrings:code]];
            [ret appendString:[self restoreLiterals:literals inString:code]];
            
            textStart = i; // Which is at the }.
        }
        else {
            i++;
        }
    }
    
    return nil;
}

+ (NSString*)replaceLiteralsInCharacters:(const unichar *)chars length:(NSUInteger)length index:(NSUInteger*)idx isInTemplate:(BOOL)isInTemplate literals:(NSMutableArray<NSString*> *)literals {
    
    // A / after one of these is the start of a regular expression. After any other word, it's division.
    static NSSet *wordsBeforeExpressions;
    static NSSet *wordsBeforeParens;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        wordsBeforeExpressions = [NSSet setWithArray:@[@"return", @"typeof", @"instanceof", @"in", @"of", @"new", @"delete", @"void", @"throw", @"case", @"do", @"else", @"yield", @"await"]];
        wordsBeforeParens      = [NSSet setWithArray:@[@"if", @"while", @"for", @"with"]];
    });
    
    NSMutableString *ret                   = [NSMutableString string];
    NSMutableArray<NSNumber*> *openParens  = [NSMutableArray array];
    NSString *lastWord                     = nil; // Only set when it's the last thing we've seen.
    BOOL slashIsDivision                   = NO;
    BOOL lastWasDot                        = NO;
    NSInteger braceDepth                   = 0;
    NSUInteger i                           = *idx;
    
    while (i < length) {
        
        unichar c    = chars[i];
        unichar next = i + 1 < length ? chars[i + 1] : 0;
        
        if (c == '/' && next == '/') {
            while (i < length && !FJSIsNewline(chars[i])) {
                i++;
            }
            continue;
        }
        
        if (c == '/' && next == '*') {
            
            NSUInteger end = i + 2;
            while (end + 1 < length && !(chars[end] == '*' && chars[end + 1] == '/')) {
                end++;
            }
            
            if (end + 1 < length) {
                // Keep the newlines, so that line numbers in exceptions are right.
                BOOL hasNewline = NO;
                for (; i < end; i++) {
                    if (FJSIsNewline(chars[i])) {
                        [ret appendFormat:@"%C", chars[i]];
                        hasNewline = YES;
                    }
                }
                
                if (!hasNewline) {
                    [ret appendString:@" "];
                }
                
                i = end + 2;
                continue;
            }
        }
        
        NSString *literal = nil;
        
        if (c == '"' && next == '"' && i + 2 < length && chars[i + 2] == '"') {
            
            NSUInteger end = i + 3;
            while (end + 2 < length && !(chars[end] == '"' && chars[end + 1] == '"' && chars[end + 2] == '"')) {
                end++;
            }
            
            if (end + 2 < length) {
                literal = [self javaScriptStringFromMultilineString:[NSString stringWithCharacters:chars + i + 3 length:end - (i + 3)]];
                i = end + 3;
            }
            else {
                // There's no end to it. Leave it in, so that it's a syntax error.
                [ret appendString:@"\"\"\""];
                i += 3;
                continue;
            }
        }
        else if (c == '`') {
            literal = [self processTemplateInCharacters:chars length:length index:&i];
            if (!literal) {
                // It goes on until the end of the script, which is a syntax error. There's nothing left to look for.
                [ret appendString:[NSString stringWithCharacters:chars + i length:length - i]];
                i = length;
                break;
            }
        }
        else if (c == '"' || c == '\'' || (c == '/' && !slashIsDivision)) {
            NSUInteger end = c == '/' ? FJSEndOfRegularExpression(chars, length, i) : FJSEndOfString(chars, length, i);
            if (end != NSNotFound) {
                literal = [NSString stringWithCharacters:chars + i length:end - i];
                i = end;
            }
        }
        
        if (literal) {
            [ret appendString:[self placeholderForLiteral:literal inLiterals:literals]];
            slashIsDivision = YES;
            lastWasDot = NO;
            lastWord = nil;
            continue;
        }
        
        if (FJSIsIdentifierCharacter(c)) {
            
            NSUInteger start = i;
            while (i < length && FJSIsIdentifierCharacter(chars[i])) {
                i++;
            }
            
            NSString *word = [NSString stringWithCharacters:chars + start length:i - start];
            [ret appendString:word];
            
            lastWord = lastWasDot ? nil : word; // foo.return is just a property.
            slashIsDivision = !lastWord || ![wordsBeforeExpressions containsObject:lastWord];
            lastWasDot = NO;
            continue;
        }
        
        if (c == '}' && isInTemplate && braceDepth == 0) {
            break;
        }
        
        [ret appendFormat:@"%C", c];
        i++;
        
        if (c == ' ' || c == '\t' || FJSIsNewline(c)) {
            continue;
        }
        
        if (c == '(') {
            [openParens addObject:@(lastWord && [wordsBeforeParens containsObject:lastWord])];
            slashIsDivision = NO;
        }
        else if (c == ')') {
            slashIsDivision = ![[openParens lastObject] boolValue]; // if (x) /foo/.test(y)
            [openParens removeLastObject];
        }
        else if ((c == '+' || c == '-') && next == c) {
            // i++ / 2, or ++/foo/.lastIndex, which nobody is going to write.
            [ret appendFormat:@"%C", c];
            i++;
        }
        else {
            braceDepth += c == '{' ? 1 : (c == '}' ? -1 : 0);
            slashIsDivision = c == ']' || c == '}';
        }
        
        lastWasDot = c == '.';
        lastWord = nil;
    }
    
    *idx = i;
    
    return ret;
}

+ (NSString*)replaceLiteralsInString:(NSString*)sourceString literals:(NSMutableArray<NSString*> *)literals {
    
    NSUInteger length = [sourceString length];
    NSMutableData *chars = [NSMutableData dataWithLength:length * sizeof(unichar)];
    [sourceString getCharacters:[chars mutableBytes] range:NSMakeRange(0, length)];
    
    NSUInteger idx = 0;
    return [self replaceLiteralsInCharacters:[chars bytes] length:length index:&idx isInTemplate:NO literals:literals];
}

+ (NSString*)preprocessForObjCStrings:(NSString*)sourceString {
    
    NSMutableString *buffer = [NSMutableString string];
    FJSTDTokenizer *tokenizer  = [FJSTDTokenizer tokenizerWithString:sourceString];
    
    tokenizer.whitespaceState.reportsWhitespaceTokens = YES;
    tokenizer.commentState.reportsCommentTokens = NO;
    
    FJSTDToken *eof                    = [FJSTDToken EOFToken];
    FJSTDToken *tok                    = nil;
    FJSTDToken *nextToken              = nil;
    
    while ((tok = [tokenizer nextToken]) != eof) {
        
        if (tok.isSymbol && [[tok stringValue] isEqualToString:@"@"]) {
            
            // woo, it's special objc stuff.
            
            nextToken = [tokenizer nextToken];
            if (nextToken.quotedString) {
                [buffer appendFormat:@"[NSString stringWithString:%@]", [nextToken stringValue]];
            }
            else {
                [buffer appendString:[tok stringValue]];
                if (nextToken != eof) {
                    [buffer appendString:[nextToken stringValue]];
                }
            }
        }
        else {
            [buffer appendString:[tok stringValue]];
        }
    }
    
    return buffer;
}

+ (BOOL)isOpenSymbol:(NSString*)tag {
    return [tag isEqualToString:@"["] || [tag isEqualToString:@"("];
}

+ (BOOL)isCloseSymbol:(NSString*)tag {
    return [tag isEqualToString:@"]"] || [tag isEqualToString:@")"];
}

+ (NSString*)fixTypeToVar:(NSString*)type {
    
    if ([type isEqualToString:@"double"]      ||
        [type isEqualToString:@"float"]       ||
        [type isEqualToString:@"CGFloat"]     ||
        [type isEqualToString:@"long"]        ||
        [type isEqualToString:@"NSInteger"]   ||
        [type isEqualToString:@"NSUInteger"]  ||
        [type isEqualToString:@"id"]          ||
        [type isEqualToString:@"bool"]        ||
        [type isEqualToString:@"BOOL"]        ||
        [type isEqualToString:@"int"])
    {
        return @"var";
    }
    
    return type;
}

// "id foo" and "int foo" are declarations. "{ id : 5 }", "foo.id", "return id;", and "id in foo" are not.
+ (BOOL)isDeclarationWithTypeAtIndex:(NSUInteger)idx inTokens:(NSArray<FJSTDToken*> *)tokens {
    
    for (NSUInteger i = idx; i > 0; i--) {
        FJSTDToken *previous = tokens[i - 1];
        if (![previous isWhitespace] && ![previous isComment]) {
            if ([[previous stringValue] isEqualToString:@"."]) {
                return NO;
            }
            break;
        }
    }
    
    for (NSUInteger i = idx + 1; i < [tokens count]; i++) {
        FJSTDToken *next = tokens[i];
        if (![next isWhitespace] && ![next isComment]) {
            return [next isWord] && ![@[@"in", @"of", @"instanceof"] containsObject:[next stringValue]];
        }
    }
    
    return NO;
}

+ (NSString*)preprocessForObjCMessagesToJS:(NSString*)sourceString {
    
    NSMutableString *buffer = [NSMutableString string];
    FJSTDTokenizer *tokenizer  = [FJSTDTokenizer tokenizerWithString:sourceString];
    
    [[tokenizer whitespaceState] setReportsWhitespaceTokens:YES];
    [[tokenizer commentState] setReportsCommentTokens:YES];
    [[tokenizer wordState] setWordChars:NO from:'-' to:'-']; // It's subtraction to us.
    
    FJSTDToken *eof                    = [FJSTDToken EOFToken];
    FJSTDToken *tok                    = nil;
    
    FJSTPSymbolGroup *currentGroup   = nil;
    
    NSMutableArray<FJSTDToken*> *tokens = [NSMutableArray array];
    while ((tok = [tokenizer nextToken]) != eof) {
        
        // The tokenizer doesn't know that identifiers can have _ and $ in them, and hands us _foo in two parts.
        FJSTDToken *previous = [tokens lastObject];
        BOOL isIdentifier    = [tok isWord] || [@[@"_", @"$"] containsObject:[tok stringValue]];
        
        if ([previous isWord] && (isIdentifier || [tok isNumber])) {
            [tokens removeLastObject];
            tok = [FJSTDToken tokenWithTokenType:FJSTDTokenTypeWord stringValue:[[previous stringValue] stringByAppendingString:[tok stringValue]] floatValue:0];
        }
        else if (isIdentifier && ![tok isWord]) {
            tok = [FJSTDToken tokenWithTokenType:FJSTDTokenTypeWord stringValue:[tok stringValue] floatValue:0];
        }
        
        [tokens addObject:tok];
    }
    
    for (NSUInteger idx = 0; idx < [tokens count]; idx++) {
        
        tok = tokens[idx];
        
        // debug(@"tok: '%@' %d", [tok description], tok.word);
        
        if ([tok isSymbol] && [self isOpenSymbol:[tok stringValue]]) {
            
            FJSTPSymbolGroup *nextGroup  = [[FJSTPSymbolGroup alloc] init];
            
            nextGroup.parent            = currentGroup;
            currentGroup                = nextGroup;
        }
        else if ([tok isSymbol] && [self isCloseSymbol:tok.stringValue]) {
            
            if (!currentGroup) {
                [buffer appendString:[tok stringValue]]; // There's one too many of these. Leave it in, so that it's a syntax error.
                continue;
            }
            
            if (currentGroup.parent) {
                [currentGroup.parent addSymbol:currentGroup];
            }
            else if ([currentGroup description]) {
                [buffer appendString:[currentGroup description]];
            }
            
            currentGroup = currentGroup.parent;
            
            continue;
        }
        
        if (currentGroup) {
            [currentGroup addSymbol:tok];
        }
        else {
            
            NSString *s = [tok stringValue];
            
            if ([self isDeclarationWithTypeAtIndex:idx inTokens:tokens]) {
                s = [self fixTypeToVar:s];
            }
            
            [buffer appendString:s];
        }
    }
    
    // Anything still open is missing its ] or ). Put it back the way it was, so we get a syntax error instead of losing the rest of the script.
    NSString *unclosed = @"";
    for (; currentGroup; currentGroup = currentGroup.parent) {
        unclosed = [[currentGroup unclosedDescription] stringByAppendingString:unclosed];
    }
    [buffer appendString:unclosed];
    
    return buffer;
}

+ (NSString*)processImports:(NSString*)sourceString withBaseURL:(NSURL*)base importedURLs:(NSMutableArray *)importedURLs {
    
    /*
     
     This is horribly wrong, and needs to be added to an overall new parser that sticks everything in a tree, makes sure we don't import the same thing twice, makes sure that spaces in front don't kill it, etc.  It's just an idea I'm playing with for now.
     
     */
    
    NSMutableString *buffer = [NSMutableString string];
    FJSTDTokenizer *tokenizer  = [FJSTDTokenizer tokenizerWithString:sourceString];
    
    [[tokenizer whitespaceState] setReportsWhitespaceTokens:YES];
    [[tokenizer commentState] setReportsCommentTokens:YES];
    
    FJSTDToken *eof                    = [FJSTDToken EOFToken];
    FJSTDToken *tok                    = nil;
    
    BOOL lastWasAtSym               = NO;
    
    while ((tok = [tokenizer nextToken]) != eof) {
        
        if ([tok isSymbol] && [[tok stringValue] isEqualToString:@"@"]) {
            if (lastWasAtSym) {
                [buffer appendString:@"@"];
            }
            lastWasAtSym = YES;
        }
        else {
            
            if (lastWasAtSym) {
                lastWasAtSym = NO;
                
                if ([tok isWord] && [[tok stringValue] isEqualToString:@"import"]) {
                    // OK, big assumptions here.  We're going to get some whitespace, adn then a quote, and then a newline.  And that's it.
                    
                    FJSTDToken *spaceToken = [tokenizer nextToken];
                    FJSTDToken *pathToken = [spaceToken isWhitespace] ? [tokenizer nextToken] : spaceToken;
                    NSString *pathInQuotes = [pathToken stringValue];
                    
                    if (![pathToken isQuotedString] || [pathInQuotes length] < 2) {
                        // Leave it alone, and JSC can complain about it.
                        [buffer appendString:@"@import"];
                        if ([spaceToken isWhitespace]) {
                            [buffer appendString:[spaceToken stringValue]];
                        }
                        if (pathToken == eof) {
                            break;
                        }
                        [buffer appendString:pathInQuotes];
                        continue;
                    }
                    
                    NSString *path = [[pathInQuotes substringWithRange:NSMakeRange(1, [pathInQuotes length]-2)] stringByExpandingTildeInPath];
                    NSURL *importURL = nil;
                    
                    if (path.length && ![[path substringWithRange:NSMakeRange(0, 1)] isEqualToString:@"/"]) {
                        importURL = [[base URLByDeletingLastPathComponent] URLByAppendingPathComponent:path];
                    } else if (base) {
                        importURL = [NSURL fileURLWithPath:path];
                    } else {
                        [buffer appendFormat:@"'Unable to import %@ becase we have no base url to import from'", path];
                    }
                    
                    if (importURL) {
                        if ([importedURLs containsObject:importURL]) {
                            [buffer appendFormat:@"// skipping already imported file from %@\n", [importURL path]];
                        } else {
                            NSError *outErr = nil;
                            NSString *s = [NSString stringWithContentsOfURL:importURL encoding:NSUTF8StringEncoding error:&outErr];
                            
                            if (s) {
                                [importedURLs addObject:importURL];
                                s = [self processImports:s withBaseURL:base importedURLs:importedURLs];
                                
                                [buffer appendFormat:@"// imported from %@\n", [importURL path]];
                                [buffer appendString:s];
                            }
                            else {
                                [buffer appendFormat:@"'Unable to import %@ because %@'", path, [outErr localizedFailureReason]];
                            }
                        }
                    }
                    
                    continue;
                }
                else {
                    [buffer appendString:@"@"];
                }
            }
            
            [buffer appendString:[tok stringValue]];
            
        }
    }
    
    if (lastWasAtSym) {
        [buffer appendString:@"@"];
    }
    
    
    
    return buffer;
}


+ (NSString*)preprocessCode:(NSString*)sourceString withBaseURL:(NSURL*)base {
    
    NSMutableArray *importedURLs = (base) ? [NSMutableArray arrayWithObject:base] : [NSMutableArray new];
    
    sourceString = [self processImports:sourceString withBaseURL:(NSURL*)base importedURLs:importedURLs];
    
    NSMutableArray<NSString*> *literals = [NSMutableArray array];
    sourceString = [self replaceLiteralsInString:sourceString literals:literals];
    sourceString = [self preprocessForObjCStrings:sourceString];
    sourceString = [self preprocessForObjCMessagesToJS:sourceString];
    sourceString = [self restoreLiterals:literals inString:sourceString];
    
    return sourceString;
}

+ (NSString*)preprocessCode:(NSString*)sourceString {
    return [self preprocessCode:sourceString withBaseURL:nil];
}

@end



@implementation FJSTPSymbolGroup
@synthesize args=_args;
@synthesize parent=_parent;

- (id)init {
    self = [super init];
    if (self != nil) {
        _args = [NSMutableArray array];
    }
    
    return self;
}


- (void)dealloc {

}

- (void)addSymbol:(id)aSymbol {
    
    if (!_openSymbol && [aSymbol isKindOfClass:[FJSTDToken class]]) {
        _openSymbol = [[aSymbol stringValue] characterAtIndex:0];
    }
    else {
        [_args addObject:aSymbol];
    }
}

- (NSString*)unclosedDescription {
    return [NSString stringWithFormat:@"%C%@", _openSymbol, [_args componentsJoinedByString:@""]];
}

- (int)nonWhitespaceCountInArray:(NSArray*)ar {
    
    int count = 0;
    
    for (__strong id f in ar) {
        
        f = [[f description] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        
        if ([f length]) {
            count++;
        }
    }
    
    return count;
    
}

// [foo bar] and [foo bar:5] are messages. [foo], [foo()], [new Foo()], [a ? b : c], and [a in b] are arrays, or something inside of an array or object.
- (BOOL)isMessage {
    
    static NSSet *notReceivers;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        notReceivers = [NSSet setWithArray:@[@"new", @"typeof", @"void", @"delete", @"await", @"yield", @"async", @"function", @"class"]];
    });
    
    id receiver = [_args firstObject];
    
    if (![receiver isKindOfClass:[FJSTPSymbolGroup class]] && (![receiver isWord] || [notReceivers containsObject:[receiver stringValue]])) {
        return NO;
    }
    
    // Skip over the whitespace, and see what the first two things after the receiver are.
    NSMutableArray *next = [NSMutableArray array];
    for (NSUInteger i = 1; i < [_args count] && [next count] < 2; i++) {
        id arg = [_args objectAtIndex:i];
        if (![arg isKindOfClass:[FJSTDToken class]] || ![arg isWhitespace]) {
            [next addObject:arg];
        }
    }
    
    FJSTDToken *selector = [next firstObject];
    if (![selector isKindOfClass:[FJSTDToken class]] || ![selector isWord]) {
        return NO;
    }
    
    if ([@[@"in", @"instanceof"] containsObject:[selector stringValue]] && [next count] > 1) {
        return [[next lastObject] isKindOfClass:[FJSTDToken class]] && [[[next lastObject] stringValue] isEqualToString:@":"];
    }
    
    return YES;
}

- (NSString*)description {
    
    NSUInteger argsCount = [_args count];
    
    if (_openSymbol == '(') {
        return [NSString stringWithFormat:@"(%@)", [_args componentsJoinedByString:@""]];
    }
    
    if (_openSymbol != '[') {
        return [NSString stringWithFormat:@"Bad FJSTPSymbolGroup! %@", _args];
    }
    
    // If it isn't an objc message, then let's just fling things back the way they were.
    if (![self isMessage]) {
        return [NSString stringWithFormat:@"[%@]", [_args componentsJoinedByString:@""]];
    }
    
    
    NSMutableString *selector   = [NSMutableString string];
    NSMutableArray *currentArgs = [NSMutableArray array];
    NSMutableArray *methodArgs  = [NSMutableArray array];
    NSString *target            = [_args objectAtIndex:0];
    NSString *lastWord          = nil;
    NSString *lastArg           = nil;
    BOOL hadSymbolAsArg         = NO;
    NSInteger braceDepth        = 0;
    NSInteger openTernaries     = 0;
    NSUInteger idx = 1;
    
    while (idx < argsCount) {
        
        id currentPassedArg = [_args objectAtIndex:idx++];
        
        FJSTDToken *currentToken = [currentPassedArg isKindOfClass:[FJSTDToken class]] ? currentPassedArg : nil;
        
        NSString *value = currentToken ? [currentToken stringValue] : [currentPassedArg description];
        
        if ([currentToken isWhitespace]) {
            
            //if ([value isEqualToString:@" "]) {
                [currentArgs addObject:value];
            //}
            
            continue;
        }
        
        if (!hadSymbolAsArg && [currentToken isSymbol]) {
            hadSymbolAsArg = YES;
        }
        
        
        
        // The colons in {a:1} and a ? b : c aren't part of the selector. And the question marks in a?.b and a ?? b don't have a colon.
        BOOL isSelectorColon = [@":" isEqualToString:value] && braceDepth <= 0 && openTernaries <= 0;
        
        if ([@"{" isEqualToString:value]) {
            braceDepth++;
        }
        else if ([@"}" isEqualToString:value]) {
            braceDepth--;
        }
        else if (braceDepth <= 0 && [@"?" isEqualToString:value]) {
            NSString *following = idx < argsCount ? [[_args objectAtIndex:idx] description] : @"";
            if (![lastArg isEqualToString:@"?"] && ![following isEqualToString:@"?"] && ![following isEqualToString:@"."]) {
                openTernaries++;
            }
        }
        else if (braceDepth <= 0 && [@":" isEqualToString:value] && openTernaries > 0) {
            openTernaries--;
        }
        
        if (isSelectorColon) {
            
            // There might be some space between the end of the selector and the colon.
            while ([currentArgs count] && ![[[currentArgs lastObject] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length]) {
                [currentArgs removeLastObject];
            }
            
            [currentArgs removeLastObject];
            
            if ([currentArgs count]) {
                [methodArgs addObject:[currentArgs componentsJoinedByString:@""]];
                [currentArgs removeAllObjects];
            }
            
            [selector appendString:lastWord ? lastWord : @""];
            [selector appendString:value];
        }
        else {
            [currentArgs addObject:[value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]];
        }
        
        lastArg  = value;
        lastWord = isSelectorColon ? nil : value;
    }
    
    
    if ([currentArgs count]) {
        [methodArgs addObject:[currentArgs componentsJoinedByString:@""]];
    }
    
    
    if (![selector length] && !hadSymbolAsArg && ([methodArgs count] == 1)) {
        [selector appendString:[methodArgs lastObject]];
        [methodArgs removeAllObjects];
    }
    
    if (![selector length] && [methodArgs count] == 1) {
        return [NSString stringWithFormat:@"[%@%@]", target, [methodArgs lastObject]];
    }
    
    if (![methodArgs count] && ![selector length]) {
        return [NSString stringWithFormat:@"[%@]", target];
    }
    
    if (![selector length] && lastWord) {
        [selector appendString:lastWord];
        [methodArgs removeLastObject];
    }
    
    
    BOOL useMsgSend = NO;
    
    if (useMsgSend) {
        NSMutableString *ret = [NSMutableString stringWithString:@"jsobjc_msgSend"];

        if ([methodArgs count]) {
            [ret appendFormat:@"%d", (int)[methodArgs count]];
        }
        
        [ret appendFormat:@"(%@, \"%@\"", target, selector];
        
        for (NSString *arg in methodArgs) {
            [ret appendFormat:@", %@", arg];
        }
        
        [ret appendString:@")"];
        
        return ret;
    }
    
    [selector replaceOccurrencesOfString:@":" withString:@"_" options:0 range:NSMakeRange(0, [selector length])];
    
    NSMutableString *ret = [NSMutableString stringWithFormat:@"%@.%@(", target, selector];
    
    if ([self nonWhitespaceCountInArray:methodArgs]) {
        
        for (NSUInteger i = 0; i < [methodArgs count]; i++) {
            
            NSString *arg = [methodArgs objectAtIndex:i];
            NSString *s = [arg description];
            NSString *t = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

            [ret appendString:s];
            
            if ([t length] && i < [methodArgs count] - 1) {
                [ret appendString:@","];
            }
        }
    }
    
    [ret appendString:@")"];
    
    return ret;
    
}

@end

