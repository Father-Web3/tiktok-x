# MovableDownload: drag CleanTok's download button anywhere on the video. Made by Father Lab.
# Copyright (C) 2026 Father Lab. SPDX-License-Identifier: GPL-3.0-only
TARGET := iphone:clang:16.5:15.0
ARCHS = arm64
include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = MovableDownload
MovableDownload_FILES = MovableDownload.m
MovableDownload_CFLAGS = -fobjc-arc -Wall -Wextra -Wno-unused-parameter
MovableDownload_FRAMEWORKS = Foundation UIKit CoreGraphics
MovableDownload_LDFLAGS = -install_name @executable_path/Frameworks/MovableDownload.dylib
MovableDownload_INSTALL_PATH = /Library/MovableDownload

include $(THEOS_MAKE_PATH)/library.mk
