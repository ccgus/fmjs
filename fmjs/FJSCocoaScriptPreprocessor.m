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

+ (NSString*)processMultilineStrings:(NSString*)sourceString {
    
    NSString *tok = @"\"\"\"";
    
    NSScanner *scanner = [NSScanner scannerWithString:sourceString];
    
    // we don't want to skip any whitespace at the front, so we give it an empty character set.
    [scanner setCharactersToBeSkipped:[NSCharacterSet characterSetWithCharactersInString:@""]];
    
    NSMutableString *ret = [NSMutableString string];
    
    while (![scanner isAtEnd]) {
        
        NSString *into = nil;
        NSString *quot = nil;
        
        if ([scanner scanUpToString:tok intoString:&into]) {
            [ret appendString:into];
        }
        
        if ([scanner scanString:tok intoString:nil]) {
            if ([scanner scanString:tok intoString:nil]) {
                [ret appendString:@"\"\""]; // An empty string is still a string.
                continue;
            }
            else if ([scanner scanUpToString:tok intoString:&quot] && [scanner scanString:tok intoString: nil]) {
                
                quot = [quot stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
                quot = [quot stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
                
                [ret appendString:@"\""];
                
                NSArray *lines = [quot componentsSeparatedByString:@"\n"];
                NSUInteger i = 0;
                while (i < [lines count] - 1) {
                    NSString *line = [lines objectAtIndex:i];
                    line = [line stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
                    [ret appendFormat:@"%@\\n", line];
                    i++;
                }
                
                NSString *line = [lines objectAtIndex:i];
                line = [line stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
                [ret appendFormat:@"%@\"", line];
            }
            else {
                // There's no end to it. Put it back, so that it's a syntax error.
                [ret appendString:tok];
                if (quot) {
                    [ret appendString:quot];
                }
            }
        }
    }
    
    return ret;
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
    
    FJSTDToken *eof                    = [FJSTDToken EOFToken];
    FJSTDToken *tok                    = nil;
    
    FJSTPSymbolGroup *currentGroup   = nil;
    
    NSMutableArray<FJSTDToken*> *tokens = [NSMutableArray array];
    while ((tok = [tokenizer nextToken]) != eof) {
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
    sourceString = [self processMultilineStrings:sourceString];
    sourceString = [self preprocessForObjCStrings:sourceString];
    sourceString = [self preprocessForObjCMessagesToJS:sourceString];
    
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

- (NSString*)description {
    
    NSUInteger argsCount = [_args count];
    
    if (_openSymbol == '(') {
        return [NSString stringWithFormat:@"(%@)", [_args componentsJoinedByString:@""]];
    }
    
    if (_openSymbol != '[') {
        return [NSString stringWithFormat:@"Bad FJSTPSymbolGroup! %@", _args];
    }
    
    BOOL firstArgIsWord         = [_args count] && ([[_args objectAtIndex:0] isKindOfClass:[FJSTDToken class]] && [[_args objectAtIndex:0] isWord]);
    BOOL firstArgIsSymbolGroup  = [_args count] && [[_args objectAtIndex:0] isKindOfClass:[FJSTPSymbolGroup class]];
    
    // objc messages start with a word.  So, if it isn't- then let's just fling things back the way they were.
    if (!firstArgIsWord && !firstArgIsSymbolGroup) {
        return [NSString stringWithFormat:@"[%@]", [_args componentsJoinedByString:@""]];
    }
    
    
    NSMutableString *selector   = [NSMutableString string];
    NSMutableArray *currentArgs = [NSMutableArray array];
    NSMutableArray *methodArgs  = [NSMutableArray array];
    NSString *target            = [_args objectAtIndex:0];
    NSString *lastWord          = nil;
    BOOL hadSymbolAsArg         = NO;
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
        
        
        
        if ([@":" isEqualToString:value]) {
            
            [currentArgs removeLastObject];
            
            if ([currentArgs count]) {
                [methodArgs addObject:[currentArgs componentsJoinedByString:@" "]];
                [currentArgs removeAllObjects];
            }
            
            [selector appendString:lastWord ? lastWord : @""];
            [selector appendString:value];
        }
        else {
            [currentArgs addObject:[value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]];
        }
        
        lastWord = value;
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

