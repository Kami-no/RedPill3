//
//  RedPillTestCase.h
//  Base class for RedPill tests — replaces XCTestCase for standalone runs
//

#import "RedPillAssertions.h"

@interface RedPillTestCase : NSObject

- (void)setUp;
- (void)tearDown;

@end

@implementation RedPillTestCase

- (void)setUp {}
- (void)tearDown {}

@end
