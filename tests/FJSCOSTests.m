//
//  FJSCOSTests.m
//  FMJSTests
//
//  Created by August Mueller on 4/29/20.
//  Copyright © 2020 Flying Meat Inc. All rights reserved.
//

#import <XCTest/XCTest.h>
#import "FJSCocoaScriptPreprocessor.h"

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

@end
