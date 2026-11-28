//
//  XCTestStub.m
//  Stub implementations for XCTestCase and XCTestSuite
//  (used only in standalone test compilation, no full XCTest needed)
//

#import "XCTest/XCTest.h"

@implementation XCTestCase
- (void)setUp {}
- (void)tearDown {}
- (void)performSelectorWithTimeout:(SEL)sel timeout:(NSTimeInterval)timeout {
    [self performSelector:sel];
}
@end

@implementation XCTestSuite
- (NSArray *)tests { return @[]; }
@end

@implementation XCTestCase (XCTestSuiteExtensions)
+ (XCTestSuite *)defaultTestSuite { return [XCTestSuite new]; }
@end
