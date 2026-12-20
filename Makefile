# Get system info
# Darwin, Linux
OS := $(strip $(shell uname -s))
# amd64, arm64, x86_64, aarch64
ARCH := $(shell uname -m)

# Name of the Desktop.js Runtime file
EXE_NAME := djs-$(shell echo $(OS) | tr A-Z a-z)-$(ARCH) # e.g. djs-darwin-arm64

SOURCE_FILES = debug.c \
			gui/fonts.c \
			gui/blob.c \
			gui/memory.c \
			gui/colors.c \
			gui/js.c \
			gui/styles.c \
			renderer/reconcile.c \
			gui/draw.c \
			events/events.c \
			events/mouse.c \
			events/keyboard.c \
			platform.c \
			main.c

LIBRARY_FILES = lib/txiki.js/libtjs.a \
				lib/txiki.js/deps/quickjs/libqjs.a \
				lib/txiki.js/deps/wasm3/source/libm3.a \
				lib/txiki.js/deps/libuv/libuv.a \
				lib/txiki.js/deps/sqlite3/libsqlite3.a \
				lib/txiki.js/deps/mimalloc/libmimalloc.a \
				lib/raylib/raylib/libraylib.a


# libcurl is only built from source on Linux (see below).
CURL_BUILD_DIR = lib/curl/build

# If this Makefile is run on macOS, include OS specific flags.
# Else if it's run on Linux, include their respective flags.
ifeq ($(OS),Darwin)
    OS_FLAGS = -rpath @executable_path/build -framework IOKit -framework Cocoa -lffi -lcurl 
else
    # On Linux the executable must not depend on shared libraries apart from glibc,
    # so that it runs on machines which don't have e.g. libcurl or libffi installed.
    # libcurl is built from source (lib/curl), because the static libcurl of most
    # distributions needs libraries which are only available as shared objects.
    CURL_LIBRARY = $(CURL_BUILD_DIR)/lib/libcurl.a
    LIBRARY_FILES += $(CURL_LIBRARY)
    TXIKI_CMAKE_FLAGS += -DCURL_INCLUDE_DIR=$(CURDIR)/lib/curl/include -DCURL_LIBRARY=$(CURDIR)/$(CURL_LIBRARY)
    # txiki.js has its own SHA1() function, which clashes with the one of the static OpenSSL.
    TXIKI_CMAKE_FLAGS += -DCMAKE_C_FLAGS=-DSHA1=tjs_SHA1
    # Ask pkg-config for the static libraries, as the dependencies of OpenSSL differ
    # between distributions (e.g. newer ones also need zstd).
    STATIC_LIBS := $(shell pkg-config --static --libs-only-l libffi openssl zlib)
    OS_FLAGS = -lpthread -Wl,-Bstatic $(STATIC_LIBS) -Wl,-Bdynamic -lm -ldl
endif

CFLAGS = -Ilib/raylib/src \
		 -Ilib/txiki.js/deps/quickjs \
		 -Ilib/txiki.js/src \
		 -Ilib/txiki.js/deps/libuv/include


# Read all source files in source/ and turn them into .o files in build/.
# This we need because we want to build the .o files with a different amount of optimization and debug information.
# Create the build/ folder first, as otherwise the path doesn't exist and the .o files cannot be created there.
SOURCE_DIR = source
BUILD_DIR = build
$(BUILD_DIR)/%.o: $(SOURCE_DIR)/%.c
	mkdir -p $(dir $@)
	clang $(CFLAGS) -c $< -o $@

# Map the .c source file to the correct .o file.
# This is needed for the linking step down below.
OBJS = $(SOURCE_FILES:%.c=$(BUILD_DIR)/%.o)


# We want to:
#	-g Generate 	source-level debug information
#	-fsanitize 		Turn on runtime checks for various forms of undefined or suspicious behavior.
# 	-O0				Disable optimization passes
#	-Wall -Wextra	Enable all error messages
DEBUG_FLAGS = -g -fsanitize=address,undefined -O0 -Wall -Wextra

RELEASE_FLAGS = -O3

.PHONY: debug
debug: CFLAGS += $(DEBUG_FLAGS)

.PHONY: release
release: CFLAGS += $(RELEASE_FLAGS)

# Link the source .o files.
# Link all the static libraries.
# Assemble all of that together.
# Create the final executable.
# No matter which OS we are on (Max/Linux)
debug release: clean $(OBJS) $(LIBRARY_FILES)
	clang $(CFLAGS) -o $(EXE_NAME) \
        $(OBJS) \
        $(LIBRARY_FILES) \
        $(OS_FLAGS)

# If we don't have the static library for txiki yet,
# build the entire library first.
# QuickJS is compiled with -Werror, so warnings introduced by newer compilers break the build.
# Its CMake file only adds the flag if COMPILER_SUPPORTS_Werror is true, so answer that check upfront.
TXIKI_CMAKE_FLAGS += -DCOMPILER_SUPPORTS_Werror=OFF

# Use the libffi of the system instead of building the copy bundled with txiki.js.
# The final executable links against the system one (-lffi, statically on Linux) anyway,
# and the bundled copy fails to build with recent versions of the autotools.
TXIKI_CMAKE_FLAGS += -DUSE_EXTERNAL_FFI=ON

# Only set on Linux: a static libcurl which only speaks HTTP(S),
# with OpenSSL and zlib as its only dependencies (both are linked statically as well).
# CURL_CA_FALLBACK lets OpenSSL look for the certificates of the system,
# as their location differs between distributions.
$(CURL_BUILD_DIR)/lib/libcurl.a:
	cmake -S lib/curl -B $(CURL_BUILD_DIR) \
		-DCMAKE_BUILD_TYPE=Release -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
		-DBUILD_SHARED_LIBS=OFF -DBUILD_STATIC_LIBS=ON -DBUILD_CURL_EXE=OFF \
		-DBUILD_TESTING=OFF -DBUILD_LIBCURL_DOCS=OFF -DBUILD_MISC_DOCS=OFF -DENABLE_CURL_MANUAL=OFF \
		-DHTTP_ONLY=ON -DCURL_USE_OPENSSL=ON -DCURL_CA_FALLBACK=ON -DCURL_ZLIB=ON \
		-DCURL_USE_LIBPSL=OFF -DCURL_USE_LIBSSH2=OFF -DCURL_USE_LIBSSH=OFF -DUSE_LIBIDN2=OFF \
		-DUSE_NGHTTP2=OFF -DCURL_BROTLI=OFF -DCURL_ZSTD=OFF -DCURL_USE_GSSAPI=OFF -DUSE_LIBRTMP=OFF
	$(MAKE) -C $(CURL_BUILD_DIR)

# Only the library is needed, not the tjs command line tool.
lib/txiki.js/libtjs.a: $(CURL_LIBRARY)
	cd lib/txiki.js/ && cmake . $(TXIKI_CMAKE_FLAGS) && $(MAKE) tjs

# If we don't have the static library for raylib yet,
# build the entire library first.
lib/raylib/raylib/libraylib.a:
	cd lib/raylib && cmake . && make

# Runs DEBUG executable with default JS debug path
# Needed by the ./run.sh script in project root.
.PHONY: run
run: debug
	DYLD_LIBRARY_PATH=build \
	./$(EXE_NAME) run ./.sandbox/javascript/index.js

# PHONY is a target which is always out of date 
# (so it will always update all of its dependencies)
.PHONY: clean
clean:
	rm -f $(OBJS) $(EXE_NAME)
	rm -rf $(BUILD_DIR)

.PHONY: install
install:
	git submodule update --init --recursive; \
	cd lib/raylib && cmake .; \
	cd ../..; \
	$(MAKE) debug
	echo "Project setup successful: $(EXE_NAME) was built."