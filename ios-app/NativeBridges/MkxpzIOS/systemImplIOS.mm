#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import "system.h"

std::string systemImpl::getSystemLanguage() {
    @autoreleasepool {
        NSString *languageCode = NSLocale.currentLocale.languageCode ?: @"en";
        NSString *countryCode = NSLocale.currentLocale.countryCode ?: @"US";
        return std::string([NSString stringWithFormat:@"%@_%@", languageCode, countryCode].UTF8String);
    }
}

std::string systemImpl::getUserName() {
    @autoreleasepool {
        return std::string((UIDevice.currentDevice.name ?: @"iOS").UTF8String);
    }
}

int systemImpl::getScalingFactor() {
    return (int)UIScreen.mainScreen.scale;
}

bool systemImpl::isWine() {
    return false;
}

bool systemImpl::isRosetta() {
    return false;
}

systemImpl::WineHostType systemImpl::getRealHostType() {
    return systemImpl::WineHostType::Mac;
}

void openSettingsWindow() {
}
