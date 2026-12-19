/*
 * Thread-specific data keys for a single thread, for the standard library of
 * Rust in commonmarker (see wasm/build_ruby.rb). The libc of WASI that ruby.wasm
 * uses has no pthread functions at all, but the standard library of Rust for
 * wasm32-wasip1 calls these to run the destructors of thread-local values.
 * WebAssembly modules here run on a single thread, which never exits.
 */

#include <errno.h>
#include <stddef.h>

typedef unsigned pthread_key_t;

#define REDMINE_KEYS_MAX 128

static void *values[REDMINE_KEYS_MAX];
static int used[REDMINE_KEYS_MAX];

int pthread_key_create(pthread_key_t *key, void (*destructor)(void *))
{
  (void)destructor; /* The only thread never exits. */
  for (unsigned i = 0; i < REDMINE_KEYS_MAX; i++) {
    if (!used[i]) {
      used[i] = 1;
      values[i] = NULL;
      *key = i;
      return 0;
    }
  }
  return EAGAIN;
}

int pthread_key_delete(pthread_key_t key)
{
  if (key >= REDMINE_KEYS_MAX || !used[key]) return EINVAL;
  used[key] = 0;
  values[key] = NULL;
  return 0;
}

void *pthread_getspecific(pthread_key_t key)
{
  return key < REDMINE_KEYS_MAX ? values[key] : NULL;
}

int pthread_setspecific(pthread_key_t key, const void *value)
{
  if (key >= REDMINE_KEYS_MAX || !used[key]) return EINVAL;
  values[key] = (void *)value;
  return 0;
}
