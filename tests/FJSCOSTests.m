//
//  FJSCOSTests.m
//  FMJSTests
//
//  Created by August Mueller on 4/29/20.
//  Copyright © 2020 Flying Meat Inc. All rights reserved.
//

#import <XCTest/XCTest.h>
#import "FJSCocoaScriptPreprocessor.h"
#import "FJSPrivate.h"
#import <fmjs/FJS.h>

@interface FJSCOSTests : XCTestCase

@end

@implementation FJSCOSTests

- (void)setUp {
    // Put setup code here. This method is called before the invocation of each test method in the class.
}

- (void)tearDown {
    // Put teardown code here. This method is called after the invocation of each test method in the class.
}

- (void)testProc1 {
    
    NSString *r = [FJSCocoaScriptPreprocessor preprocessCode:@"[jstalk include:'acornsetup.jstalk'];"];
    
    XCTAssert([r isEqualToString:@"jstalk.include_( 'acornsetup.jstalk');"]);
}

- (void)testMultilineStrings {
    
    NSString *r = [FJSCocoaScriptPreprocessor preprocessCode:@"var a = \"\"\"x\ny\"\"\";"];
    XCTAssertEqualObjects(r, @"var a = \"x\\ny\";");
    
    // An empty one is still a string.
    r = [FJSCocoaScriptPreprocessor preprocessCode:@"var a = \"\"\"\"\"\";"];
    XCTAssertEqualObjects(r, @"var a = \"\";");
}

- (void)testUnfinishedScripts {
    
    // These all need to make it to JavaScriptCore, so it can say there's a syntax error.
    for (NSString *script in @[@"foo(1; bar();", @"[foo bar", @"a];", @"a)", @"@", @"x @", @"@import", @"@import ", @"@import{", @"@import 5", @"a = \"\"\"b"]) {
        XCTAssertEqualObjects([FJSCocoaScriptPreprocessor preprocessCode:script], script);
    }
}

- (void)testTypesAreOnlyReplacedInDeclarations {
    
    NSString *r = [FJSCocoaScriptPreprocessor preprocessCode:@"id a = 1; int  b; CGFloat c = 2;"];
    XCTAssertEqualObjects(r, @"var a = 1; var  b; var c = 2;");
    
    for (NSString *script in @[@"var o = {id: 5, float: 2};", @"o.id = 5;", @"o.id\nfoo", @"{ return id; }", @"b = id in o;"]) {
        XCTAssertEqualObjects([FJSCocoaScriptPreprocessor preprocessCode:script], script);
    }
}

- (void)testJavaScriptIsLeftAlone {
    
    // None of these have any Objective-C in them.
    NSArray *scripts = @[
        @"x[a ? 0 : 2]",
        @"[a ? b : c]",
        @"[new Date(0)]",
        @"[typeof 5, void 0]",
        @"[await foo]",
        @"[y in z]",
        @"[y instanceof z]",
        @"[a[0]]",
        @"[f()]",
        @"[a- b]",
        @"[a\n]",
        @"[[1, 2].length ? 3 : 4]",
        @"o[typeof 'x' == 'string' ? 'k' : 'z']",
        @"`[foo bar] http://example.com /* hi */`",
        @"`${`[a b]`} [c d:5]`",
        @"'it\\'s [a b]'",
        @"\"\\\"[a b]\"",
        @"/[a b]\\/\\//.test('b')",
        @"if (x) /[a b]/.test(y)",
        @"return /[a:b]/g",
        @"a / b / c",
        @"i++ / 2 / [a, b].length",
        @"'\"\"\"'",
        @"@@",
        @"`${",
        @"`${`${`${",
    ];
    
    for (NSString *script in scripts) {
        XCTAssertEqualObjects([FJSCocoaScriptPreprocessor preprocessCode:script], script);
    }
}

- (void)testMessages {
    
    NSDictionary *scripts = @{
        @"[foo bar]":                       @"foo.bar()",
        @"[[foo alloc] init]":              @"foo.alloc().init()",
        @"[foo bar:1 baz:[a b]]":           @"foo.bar_baz_(1,a.b())",
        @"[foo bar :1]":                    @"foo.bar_(1)",
        @"[_foo _bar:$x]":                  @"_foo._bar_($x)",
        @"[foo bar:a ? b : c baz:2]":       @"foo.bar_baz_(a?b:c,2)",
        @"[foo bar:a ?? b baz:c?.d]":       @"foo.bar_baz_(a??b,c?.d)",
        @"[foo bar:{a:1, b:2} baz:3]":      @"foo.bar_baz_({a:1,b:2},3)",
        @"[foo bar:x => x === 1 baz:2]":    @"foo.bar_baz_(x=>x===1,2)",
        @"[foo bar:/a:b/ baz:`c:d`]":       @"foo.bar_baz_(/a:b/,`c:d`)",
        @"`${[foo bar]} [foo bar]`":        @"`${foo.bar()}[foobar]`",
    };
    
    for (NSString *script in scripts) {
        NSString *r = [FJSCocoaScriptPreprocessor preprocessCode:script];
        XCTAssertEqualObjects([r stringByReplacingOccurrencesOfString:@" " withString:@""], [scripts objectForKey:script], @"%@", script);
    }
}

- (void)testCommentsKeepTheirNewlines {
    
    NSString *r = [FJSCocoaScriptPreprocessor preprocessCode:@"var a = 1 /* x\ny */ var b = 2; // [a b]\nb"];
    XCTAssertEqualObjects(r, @"var a = 1 \n var b = 2; \nb");
    
    // Which means the line numbers are right.
    FJSRuntime *runtime = [FJSRuntime new];
    __block NSString *line = nil;
    [runtime setExceptionHandler:^(FJSRuntime *rt, NSException *exception) {
        line = [NSString stringWithFormat:@"%@", [[exception userInfo] objectForKey:@"line"]];
    }];
    
    [runtime evaluateScript:[FJSCocoaScriptPreprocessor preprocessCode:@"/* one\ntwo\nthree */\nthrow new Error('four');"]];
    XCTAssertEqualObjects(line, @"4");
    [runtime shutdown];
}

- (void)testEscapesInMultilineStrings {
    
    NSString *r = [FJSCocoaScriptPreprocessor preprocessCode:@"\"\"\"a \\\"b\\\" \"c\"\n[d e] // f\"\"\""];
    XCTAssertEqualObjects(r, @"\"a \\\"b\\\" \\\"c\\\"\\n[d e] // f\"");
}

@end
