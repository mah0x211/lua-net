rockspec_format = "3.0"
package = "net"
version = "0.42.0-1"
source = {
    url = "git+https://github.com/mah0x211/lua-net.git",
    tag = "v0.42.0",
}
description = {
    summary = "net module",
    homepage = "https://github.com/mah0x211/lua-net",
    license = "MIT/X11",
    maintainer = "Masatoshi Fukunaga",
}
dependencies = {
    "lua >= 5.1",
    "configh >= 0.6.0",
    "errno >= 0.3.0",
    "error >= 0.8.0",
    "gpoll >= 0.8",
    "metamodule >= 0.3.3",
    "lauxhlib >= 0.6.2",
    "time-clock >= 0.6.0",
    "xpcall >= 0.2.0",
}
external_dependencies = {
    -- external_dependencies field must be defined to preventing luarocks
    -- autodetecting dependencies and causing build failure when the
    -- dependencies are not found.
}
build_dependencies = {
    "luarocks-build-hooks >= 0.8.0",
}
build = {
    type = "hooks",
    before_build = {
        "$(pkgconfig)",
        "$(extra-vars)",
        "$(configh)",
        "scripts/build-shared.lua",
    },
    pkgconfig_dependencies = {
        ["OPENSSL"] = {
            header = "openssl/ssl.h",
            library = "ssl",
        },
    },
    extra_variables = {
        CFLAGS = "-Wall -Wno-trigraphs -Wmissing-field-initializers -Wreturn-type -Wmissing-braces -Wparentheses -Wno-switch -Wunused-function -Wunused-label -Wunused-parameter -Wunused-variable -Wunused-value -Wuninitialized -Wunknown-pragmas -Wshadow -Wsign-compare",
    },
    conditional_variables = {
        NET_COVERAGE = {
            CFLAGS = "--coverage",
            LIBFLAG = "--coverage",
        },
    },
    modules = {
        net = "net.lua",
        ["net.addrinfo"] = {
            sources = {
                "src/addrinfo.c",
            },
            incdirs = {
                "src",
                "$(DEP_ERROR_INCDIR)",
                "$(DEP_LAUXHLIB_INCDIR)",
            },
            configh = {
                output = "src/config.h",
                output_status = true,
                cc = "$(CC)",
                features = {
                    "_GNU_SOURCE",
                },
                members = {
                    ["sys/socket.h"] = {
                        ["struct sockaddr"] = {
                            "sa_len",
                        },
                    },
                },
            },
        },
        ["net.device"] = {
            sources = "src/device.c",
            incdirs = {
                "$(DEP_LAUXHLIB_INCDIR)",
                "$(DEP_ERRNO_INCDIR)",
            },
        },
        ["net.socket"] = {
            sources = {
                "src/socket.c",
                "src/cmsghdr.c",
                "src/scm_rights.c",
                "src/gcthread.c",
            },
            incdirs = {
                "src",
                "src/shared",
                "$(DEP_ERROR_INCDIR)",
                "$(DEP_LAUXHLIB_INCDIR)",
                "$(DEP_ERRNO_INCDIR)",
            },
            libdirs = {
                "$(NET_SHARED_LIBDIR)",
            },
            libraries = {
                "$(NET_SHARED_LIB)",
            },
            configh = {
                output = "src/config.h",
                output_status = true,
                cc = "$(CC)",
                features = {
                    "_GNU_SOURCE",
                },
                funcs = {
                    ["sys/socket.h"] = {
                        "accept4",
                        "sendfile",
                    },
                    ["sys/sendfile.h"] = {
                        "sendfile",
                    },
                },
                members = {
                    ["sys/socket.h"] = {
                        ["struct sockaddr"] = {
                            "sa_len",
                        },
                    },
                },
            },
        },
        ["net.deadline"] = "lib/deadline.lua",
        ["net.unix"] = "lib/unix.lua",
        ["net.stream"] = "lib/stream.lua",
        ["net.stream.unix"] = "lib/stream/unix.lua",
        ["net.stream.inet"] = "lib/stream/inet.lua",
        ["net.dgram"] = "lib/dgram.lua",
        ["net.dgram.inet"] = "lib/dgram/inet.lua",
        ["net.dgram.unix"] = "lib/dgram/unix.lua",
        ["net.tls"] = "lib/tls.lua",
        ["net.openssl"] = {
            sources = "src/openssl.c",
            incdirs = {
                "src/shared",
                "$(DEP_LAUXHLIB_INCDIR)",
                "$(OPENSSL_INCDIR)",
            },
            libdirs = {
                "$(NET_SHARED_LIBDIR)",
                "$(OPENSSL_LIBDIR)",
            },
            libraries = {
                "$(NET_SHARED_LIB)",
                "$(OPENSSL_LIB)",
            },
        },
        ["net.tls.cache"] = {
            sources = {
                "src/tls_cache.c",
            },
            incdirs = {
                "src",
                "src/shared",
                "$(DEP_LAUXHLIB_INCDIR)",
                "$(OPENSSL_INCDIR)",
            },
            libdirs = {
                "$(NET_SHARED_LIBDIR)",
                "$(OPENSSL_LIBDIR)",
            },
            libraries = {
                "$(NET_SHARED_LIB)",
                "$(OPENSSL_LIB)",
            },
        },
        ["net.tls.unix"] = "lib/tls/unix.lua",
        ["net.tls.stream"] = "lib/tls/stream.lua",
        ["net.tls.stream.inet"] = "lib/tls/stream/inet.lua",
        ["net.tls.stream.unix"] = "lib/tls/stream/unix.lua",
        ["net.tls.context"] = {
            sources = {
                "src/tls_context.c",
                "src/tls_bio.c",
            },
            incdirs = {
                "src/shared",
                "$(DEP_ERROR_INCDIR)",
                "$(DEP_LAUXHLIB_INCDIR)",
                "$(OPENSSL_INCDIR)",
            },
            libdirs = {
                "$(NET_SHARED_LIBDIR)",
                "$(OPENSSL_LIBDIR)",
            },
            libraries = {
                "$(NET_SHARED_LIB)",
                "$(OPENSSL_LIB)",
            },
        },
        ["net.tls.client"] = {
            sources = "src/tls_client.c",
            incdirs = {
                "src/shared",
                "$(DEP_ERROR_INCDIR)",
                "$(DEP_LAUXHLIB_INCDIR)",
                "$(OPENSSL_INCDIR)",
            },
            libdirs = {
                "$(OPENSSL_LIBDIR)",
            },
            libraries = {
                "$(OPENSSL_LIB)",
            },
        },
        ["net.tls.server"] = {
            sources = {
                "src/tls_server.c",
            },
            incdirs = {
                "src/shared",
                "$(DEP_ERROR_INCDIR)",
                "$(DEP_LAUXHLIB_INCDIR)",
                "$(OPENSSL_INCDIR)",
            },
            libdirs = {
                "$(NET_SHARED_LIBDIR)",
                "$(OPENSSL_LIBDIR)",
            },
            libraries = {
                "$(NET_SHARED_LIB)",
                "$(OPENSSL_LIB)",
            },
        },
    },
}
