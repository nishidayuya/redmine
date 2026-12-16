/*
 * Functions that the libc of WASI lacks, for building libxml2 and libxslt (in
 * Nokogiri) for WebAssembly. wasm/build_ruby.rb includes this file in every
 * compilation of them with "-include".
 */
#ifndef REDMINE_WASI_COMPAT_H
#define REDMINE_WASI_COMPAT_H

#include <errno.h>

/* WASI has no file descriptor duplication. libxml2 uses it only for I/O on
   file descriptors, which Nokogiri does not use. */
static inline int redmine_wasi_dup(int fd)
{
  (void)fd;
  errno = ENOTSUP;
  return -1;
}
#define dup redmine_wasi_dup

#endif
