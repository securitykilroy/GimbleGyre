//
//  GimbleGyreExtensionParameterAddresses.h
//  GimbleGyreExtension
//
//  Created by Ric Messier on 12/8/26.
//

#pragma once

#include <AudioToolbox/AUParameters.h>

typedef NS_ENUM(AUParameterAddress, GimbleGyreExtensionParameterAddress) {
    motion = 0,     // indexed: Circle, Ping-Pong, Front/Back, Figure-8, Random
    direction = 1,  // indexed: Clockwise, Counter-clockwise
    syncMode = 2,       // boolean: 0 = free (Hz), 1 = tempo sync
    rate = 3,       // Hz, free mode
    division = 4,   // indexed note value, sync mode
    depth = 5,      // percent
    rotation = 6,   // degrees
    width = 7,      // percent, stereo input spread
    mix = 8         // percent
};
