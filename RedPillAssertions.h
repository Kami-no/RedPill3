//
//  RedPillAssertions.h
//  Simple assertion macros for standalone test runs
//

#import <Foundation/Foundation.h>

// Custom assert that throws NSException on failure
#define _RP_ASSERT(_expr, _file, _line, _msg) \
    do { \
        if (!(_expr)) { \
            @throw [NSException exceptionWithName:@"AssertionFailure" \
                                          reason:[NSString stringWithFormat:@"%@ (at %s:%d)", _msg ?: @"", _file, _line] \
                                        userInfo:nil]; \
        } \
    } while (0)

#define _RP_ASSERT_EQ(_a, _b, _file, _line, _msg) \
    do { \
        id va = @(_a); id vb = @(_b); \
        if (![va isEqual:vb]) { \
            @throw [NSException exceptionWithName:@"AssertEqual" \
                                          reason:[NSString stringWithFormat:@"%@: expected %@, got %@ (at %s:%d)", _msg ?: @"", va, vb, _file, _line] \
                                        userInfo:nil]; \
        } \
    } while (0)

#define XCTAssertEqual(_a, _b, _msg) _RP_ASSERT_EQ(_a, _b, __FILE__, __LINE__, _msg)
#define XCTAssertEqualWithAccuracy(_a, _b, _acc, _msg) \
    _RP_ASSERT(ABS((_a) - (_b)) < (_acc), _msg ?: @"", __FILE__, __LINE__)
#define XCTAssertEqualObjects(_a, _b, _msg) \
    _RP_ASSERT(([_a isEqual:(_b)]) || ([(_a) isEqual:(_b)]), _msg ?: @"", __FILE__, __LINE__)
#define XCTAssertNotNil(_a, _msg) _RP_ASSERT((_a) != nil, _msg ?: @"", __FILE__, __LINE__)
#define XCTAssertNil(_a, _msg) _RP_ASSERT((_a) == nil, _msg ?: @"", __FILE__, __LINE__)
#define XCTAssert(_expr, _msg) _RP_ASSERT((_expr), _msg ?: @"", __FILE__, __LINE__)
#define XCTAssertTrue(_expr, _msg) _RP_ASSERT((_expr), _msg ?: @"", __FILE__, __LINE__)
#define XCTAssertFalse(_expr, _msg) _RP_ASSERT(!(_expr), _msg ?: @"", __FILE__, __LINE__)
#define XCTAssertGreaterThan(_a, _b, _msg) _RP_ASSERT((NSUInteger)(_a) > (NSUInteger)(_b), _msg ?: @"", __FILE__, __LINE__)
#define XCTAssertLessThan(_a, _b, _msg) _RP_ASSERT((NSUInteger)(_a) < (NSUInteger)(_b), _msg ?: @"", __FILE__, __LINE__)
#define XCTAssertGreaterThanOrEqual(_a, _b, _msg) _RP_ASSERT((NSUInteger)(_a) >= (NSUInteger)(_b), _msg ?: @"", __FILE__, __LINE__)

// Suppress XCTestAssertions.h from being used
#ifdef __XCTASSERTIONS_H
#undef __XCTASSERTIONS_H
#endif
