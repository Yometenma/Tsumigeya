#import <Foundation/Foundation.h>
#import <SDL.h>
#import "filesystemImpl.h"
#import "util/exception.h"

#define PATHTONS(str) [NSFileManager.defaultManager stringWithFileSystemRepresentation:str length:strlen(str)]
#define NSTOPATH(str) [NSFileManager.defaultManager fileSystemRepresentationWithPath:str]

bool filesystemImpl::fileExists(const char *path) {
    @autoreleasepool {
        return [NSFileManager.defaultManager fileExistsAtPath:PATHTONS(path)];
    }
}

std::string filesystemImpl::contentsOfFileAsString(const char *path) {
    @autoreleasepool {
        NSError *err = nil;
        NSString *data = [NSString stringWithContentsOfFile:PATHTONS(path) encoding:NSUTF8StringEncoding error:&err];
        if (!data) {
            throw Exception(Exception::MKXPError, "Failed to read file %s: %s", path, err.localizedDescription.UTF8String);
        }
        return std::string(data.UTF8String);
    }
}

bool filesystemImpl::setCurrentDirectory(const char *path) {
    @autoreleasepool {
        return [NSFileManager.defaultManager changeCurrentDirectoryPath:PATHTONS(path)];
    }
}

std::string filesystemImpl::getCurrentDirectory() {
    @autoreleasepool {
        return std::string(NSTOPATH(NSFileManager.defaultManager.currentDirectoryPath));
    }
}

std::string filesystemImpl::normalizePath(const char *path, bool preferred, bool absolute) {
    @autoreleasepool {
        NSString *nspath = PATHTONS(path).stringByStandardizingPath;
        NSString *pwd = [NSString stringWithFormat:@"%@/", NSFileManager.defaultManager.currentDirectoryPath];
        if (!absolute) {
            nspath = [nspath stringByReplacingOccurrencesOfString:pwd withString:@""];
        }
        nspath = [nspath stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
        return std::string(NSTOPATH(nspath));
    }
}

std::string filesystemImpl::getDefaultGameRoot() {
    @autoreleasepool {
        return std::string(NSTOPATH(NSFileManager.defaultManager.currentDirectoryPath));
    }
}

std::string filesystemImpl::selectPath(SDL_Window *win, const char *msg, const char *prompt) {
    return std::string();
}
