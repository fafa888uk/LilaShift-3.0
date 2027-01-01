// SPDX-License-Identifier: GPL-3.0-only
//
// Bridging header for the kernel lab app target. Exposes the
// channel's Objective-C backend facade to the target's Swift
// code, mirroring what the shipping app's bridging header does
// for the same facade.
#import "KernelBackend.h"
#import "KernelPrimitives.h"
