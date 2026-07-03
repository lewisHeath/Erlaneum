PROJECT = erlaneum
PROJECT_DESCRIPTION = An Erlang Ethereum client
PROJECT_VERSION = 0.1.0

LOCAL_DEPS = inets ssl
LDLIBS = -lsecp256k1

include erlang.mk
