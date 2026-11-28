//
//  XCTest.h (stub for standalone test compilation)
//  Assertion macros for running tests without the full XCTest framework.
//  XCTestCase+XCTestSuite implementations are in XCTestStub.m.
//

#ifndef REDPILL_XCTEST_H
#define REDPILL_XCTEST_H

#import <Foundation/Foundation.h>
#import <stdlib.h>
#import <math.h>

// XCTestCase is declared here but implemented in XCTestStub.m
@interface XCTestCase : NSObject
- (void)setUp;
- (void)tearDown;
- (void)performSelectorWithTimeout:(SEL)sel timeout:(NSTimeInterval)timeout;
@end

@interface XCTestSuite : NSObject
@property (readonly, copy) NSArray *tests;
@end

@interface XCTestCase (XCTestSuiteExtensions)
+ (XCTestSuite *)defaultTestSuite;
@end

#pragma mark - Assertion helpers

#define _XCTThrow(msg) \
    @throw [NSException exceptionWithName:@"XCTAssertionFailure" \
                                  reason:(msg) \
                                userInfo:@{}]

#define _XCTStubAssertTrue(test, expr, exprStr, ...) \
    do { id _xct_msg = [NSString stringWithFormat:@"Test assertion failure: %@", exprStr]; \
         if (!(expr)) _XCTThrow(_xct_msg); } while (0)

#define _XCTStubAssertFalse(test, expr, exprStr, ...) \
    do { id _xct_msg = [NSString stringWithFormat:@"Test assertion failure: %@", exprStr]; \
         if ((expr)) _XCTThrow(_xct_msg); } while (0)

#define _XCTStubAssertNil(test, expr, exprStr, ...) \
    do { id _xct_msg = [NSString stringWithFormat:@"Test assertion failure: %@", exprStr]; \
         if ((expr) != nil) _XCTThrow(_xct_msg); } while (0)

#define _XCTStubAssertNotNil(test, expr, exprStr, ...) \
    do { id _xct_msg = [NSString stringWithFormat:@"Test assertion failure: %@", exprStr]; \
         if ((expr) == nil) _XCTThrow(_xct_msg); } while (0)

#define _XCTStubAssertEqualObjects(test, expr1, expr1Str, expr2, expr2Str, ...) \
    do { id _xct_e1 = (expr1); id _xct_e2 = (expr2); \
         if (_xct_e1 != _xct_e2 && ![_xct_e1 isEqual:_xct_e2]) { \
             id _xct_msg = [NSString stringWithFormat:@"Test assertion failure: %@ == %@", expr1Str, expr2Str]; \
             _XCTThrow(_xct_msg); } } while (0)

#define _XCTStubAssertNotEqualObjects(test, expr1, expr1Str, expr2, expr2Str, ...) \
    do { id _xct_e1 = (expr1); id _xct_e2 = (expr2); \
         if (_xct_e1 == _xct_e2 || [_xct_e1 isEqual:_xct_e2]) { \
             id _xct_msg = [NSString stringWithFormat:@"Test assertion failure: %@ != %@", expr1Str, expr2Str]; \
             _XCTThrow(_xct_msg); } } while (0)

#define _XCTStubAssertEqual(test, expr1, expr1Str, expr2, expr2Str, ...) \
    do { id _xct_msg = [NSString stringWithFormat:@"Test assertion failure: %@ == %@", expr1Str, expr2Str]; \
         if ((expr1) != (expr2)) _XCTThrow(_xct_msg); } while (0)

#define _XCTStubAssertNotEqual(test, expr1, expr1Str, expr2, expr2Str, ...) \
    do { id _xct_msg = [NSString stringWithFormat:@"Test assertion failure: %@ != %@", expr1Str, expr2Str]; \
         if ((expr1) == (expr2)) _XCTThrow(_xct_msg); } while (0)

#define _XCTStubAssertEqualWithAccuracy(test, expr1, expr1Str, expr2, expr2Str, accuracy, accuracyStr, ...) \
    do { id _xct_msg = [NSString stringWithFormat:@"Test assertion failure: %@ == %@ (± %g)", expr1Str, expr2Str, accuracy]; \
         if (fabs((expr1) - (expr2)) >= (accuracy)) _XCTThrow(_xct_msg); } while (0)

#define _XCTStubAssertNotEqualWithAccuracy(test, expr1, expr1Str, expr2, expr2Str, accuracy, accuracyStr, ...) \
    do { id _xct_msg = [NSString stringWithFormat:@"Test assertion failure: %@ != %@ (± %g)", expr1Str, expr2Str, accuracy]; \
         if (fabs((expr1) - (expr2)) < (accuracy)) _XCTThrow(_xct_msg); } while (0)

#define _XCTStubAssertGreaterThan(test, expr1, expr1Str, expr2, expr2Str, ...) \
    do { id _xct_msg = [NSString stringWithFormat:@"Test assertion failure: %@ > %@", expr1Str, expr2Str]; \
         if (!((expr1) > (expr2))) _XCTThrow(_xct_msg); } while (0)

#define _XCTStubAssertGreaterThanOrEqual(test, expr1, expr1Str, expr2, expr2Str, ...) \
    do { id _xct_msg = [NSString stringWithFormat:@"Test assertion failure: %@ >= %@", expr1Str, expr2Str]; \
         if (!((expr1) >= (expr2))) _XCTThrow(_xct_msg); } while (0)

#define _XCTStubAssertLessThan(test, expr1, expr1Str, expr2, expr2Str, ...) \
    do { id _xct_msg = [NSString stringWithFormat:@"Test assertion failure: %@ < %@", expr1Str, expr2Str]; \
         if (!((expr1) < (expr2))) _XCTThrow(_xct_msg); } while (0)

#define _XCTStubAssertLessThanOrEqual(test, expr1, expr1Str, expr2, expr2Str, ...) \
    do { id _xct_msg = [NSString stringWithFormat:@"Test assertion failure: %@ <= %@", expr1Str, expr2Str]; \
         if (!((expr1) <= (expr2))) _XCTThrow(_xct_msg); } while (0)

#define _XCTStubAssertIdentical(test, expr1, expr1Str, expr2, expr2Str, ...) \
    do { id _xct_msg = [NSString stringWithFormat:@"Test assertion failure: %@ == %@", expr1Str, expr2Str]; \
         if ((expr1) != (expr2)) _XCTThrow(_xct_msg); } while (0)

#define _XCTStubAssertNotIdentical(test, expr1, expr1Str, expr2, expr2Str, ...) \
    do { id _xct_msg = [NSString stringWithFormat:@"Test assertion failure: %@ != %@", expr1Str, expr2Str]; \
         if ((expr1) == (expr2)) _XCTThrow(_xct_msg); } while (0)

#define _XCTStubAssertThrows(test, expr, ...) do { } while (0)
#define _XCTStubAssertNoThrow(test, expr, ...) do { } while (0)
#define _XCTStubFail(test, ...) _XCTThrow(@"XCTFail")

#pragma mark - Public XCTAssert* macros (matching XCTest signature)

#define XCTFail(...) _XCTStubFail(nil)

#define XCTAssertNil(expression, ...) _XCTStubAssertNil(nil, expression, @#expression)
#define XCTAssertNotNil(expression, ...) _XCTStubAssertNotNil(nil, expression, @#expression)
#define XCTAssert(expression, ...) _XCTStubAssertTrue(nil, expression, @#expression)
#define XCTAssertTrue(expression, ...) _XCTStubAssertTrue(nil, expression, @#expression)
#define XCTAssertFalse(expression, ...) _XCTStubAssertFalse(nil, expression, @#expression)

#define XCTAssertEqualObjects(expression1, expression2, ...) _XCTStubAssertEqualObjects(nil, expression1, @#expression1, expression2, @#expression2)
#define XCTAssertNotEqualObjects(expression1, expression2, ...) _XCTStubAssertNotEqualObjects(nil, expression1, @#expression1, expression2, @#expression2)

#define XCTAssertEqual(expression1, expression2, ...) _XCTStubAssertEqual(nil, expression1, @#expression1, expression2, @#expression2)
#define XCTAssertNotEqual(expression1, expression2, ...) _XCTStubAssertNotEqual(nil, expression1, @#expression1, expression2, @#expression2)

#define XCTAssertEqualWithAccuracy(expression1, expression2, accuracy, ...) _XCTStubAssertEqualWithAccuracy(nil, expression1, @#expression1, expression2, @#expression2, accuracy, @#accuracy)
#define XCTAssertNotEqualWithAccuracy(expression1, expression2, accuracy, ...) _XCTStubAssertNotEqualWithAccuracy(nil, expression1, @#expression1, expression2, @#expression2, accuracy, @#accuracy)

#define XCTAssertGreaterThan(expression1, expression2, ...) _XCTStubAssertGreaterThan(nil, expression1, @#expression1, expression2, @#expression2)
#define XCTAssertGreaterThanOrEqual(expression1, expression2, ...) _XCTStubAssertGreaterThanOrEqual(nil, expression1, @#expression1, expression2, @#expression2)
#define XCTAssertLessThan(expression1, expression2, ...) _XCTStubAssertLessThan(nil, expression1, @#expression1, expression2, @#expression2)
#define XCTAssertLessThanOrEqual(expression1, expression2, ...) _XCTStubAssertLessThanOrEqual(nil, expression1, @#expression1, expression2, @#expression2)

#define XCTAssertIdentical(expression1, expression2, ...) _XCTStubAssertIdentical(nil, expression1, @#expression1, expression2, @#expression2)
#define XCTAssertNotIdentical(expression1, expression2, ...) _XCTStubAssertNotIdentical(nil, expression1, @#expression1, expression2, @#expression2)

#define XCTAssertThrows(expression, ...) _XCTStubAssertThrows(nil, expression)
#define XCTAssertNoThrow(expression, ...) _XCTStubAssertNoThrow(nil, expression)

#endif // REDPILL_XCTEST_H
