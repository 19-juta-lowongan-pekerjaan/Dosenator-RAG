// Dosenator native engine: a small, stable C API over llama.cpp.
//
// The Flutter app talks to this library through dart:ffi. Everything runs on
// the device (self-hosted / embedded): the RWKV-V7 GGUF model is memory-mapped
// from app storage and evaluated on the phone's CPU by ggml.
//
// Threading: a handle is used by one thread at a time (the Dart worker
// isolate). dz_cancel() is the only call that may come from another thread.
#pragma once

#include <stdint.h>

#if defined(_WIN32)
#define DZ_API __declspec(dllexport)
#else
#define DZ_API __attribute__((visibility("default"))) __attribute__((used))
#endif

#ifdef __cplusplus
extern "C" {
#endif

// Status codes returned by dz_next().
#define DZ_EOG      (-1)  // model produced an end-of-generation token
#define DZ_ERROR    (-2)  // llama_process() failed
#define DZ_ABORTED  (-3)  // dz_cancel() was called
#define DZ_CTX_FULL (-4)  // context window exhausted

// Load the ggml backends and initialise llama.cpp. Call once per process
// (repeated calls are ignored). lib_dir may be NULL: the directory of this
// library is then used to look for the ggml CPU variants (Android).
DZ_API void dz_backend_init(const char * lib_dir);

// "CPU : NEON = 1 | DOTPROD = 1 | ..." — what this build/device supports.
DZ_API const char * dz_system_info(void);

// Load a GGUF model. embedding != 0 creates an embedding context (for the
// RAG retriever) instead of a text-generation context. Returns NULL on
// failure and writes the reason into err.
DZ_API void * dz_load(const char * path, int32_t n_ctx, int32_t n_threads,
                      int32_t embedding, char * err, int32_t err_len);

DZ_API void dz_free(void * handle);

// Model facts as a small JSON object (arch, name, params, size, n_embd,
// n_layer, n_vocab, state_bytes, recurrent). Returns bytes written or <0.
DZ_API int32_t dz_info(void * handle, char * buf, int32_t buf_len);

// Number of tokens text produces with the model's tokenizer.
DZ_API int32_t dz_token_count(void * handle, const char * text);

// Start a new generation: resets the recurrent state, builds the sampler
// chain, tokenizes and prefills the prompt. Returns the number of prompt
// tokens, or a negative error code.
DZ_API int32_t dz_begin(void * handle, const char * prompt,
                        float temperature, float top_p, int32_t top_k,
                        float presence_penalty, float frequency_penalty,
                        float repeat_penalty, int32_t penalty_last_n,
                        uint32_t seed);

// Produce the next token. Writes its raw UTF-8 bytes (possibly a partial
// multi-byte sequence) to buf and returns the byte count (>= 0), or one of
// the DZ_* status codes.
DZ_API int32_t dz_next(void * handle, char * buf, int32_t buf_len);

// Ask a running dz_begin()/dz_next() to stop. Safe from any thread.
DZ_API void dz_cancel(void * handle);

// Timings of the last generation: [prompt_ms, prompt_tokens, gen_ms, gen_tokens].
DZ_API void dz_stats(void * handle, double * out4);

// Sentence embedding (pooled by the model, L2-normalised). Returns the
// dimension written to out, or a negative error code.
DZ_API int32_t dz_embed(void * handle, const char * text, float * out, int32_t max_dim);

#ifdef __cplusplus
}
#endif
