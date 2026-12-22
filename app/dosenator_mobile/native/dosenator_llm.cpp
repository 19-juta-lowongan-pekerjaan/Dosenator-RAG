// Dosenator native engine — see dosenator_llm.h for the API contract.
//
// RWKV-V7 itself is implemented by llama.cpp (src/models/rwkv7*.cpp and the
// ggml_rwkv_wkv7 operator, which performs the generalized delta-rule state
// update S_t = S_{t-1}(diag(w_t) - k^T(a*k)) + v^T k). This file only drives
// it: tokenize -> prefill -> sample token by token, with a constant-size
// recurrent state instead of a growing KV cache.

#include "dosenator_llm.h"

#include "ggml-backend.h"
#include "ggml.h"
#include "llama.h"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <string>
#include <vector>

#if defined(__ANDROID__)
#include <android/log.h>
#endif
#if !defined(_WIN32)
#include <dlfcn.h>
#endif
#if defined(__linux__) || defined(__ANDROID__)
#include <sched.h>
#include <unistd.h>
#endif

namespace {

// ggml spawns its compute threads from the calling thread, and they inherit
// its CPU affinity. Some Android skins pin app threads to the big cores only
// (HyperOS: CPUs 6-7 of 8 on a Dimensity 7025), so n_threads > 2 meant
// several spinning threads sharing two cores: 8 threads ran at 0.1 tok/s.
// Let the calling thread (and so the workers) use every core again; the
// scheduler still prefers the big ones for busy threads.
void unpin_thread() {
#if defined(__linux__) || defined(__ANDROID__)
    const long n = sysconf(_SC_NPROCESSORS_CONF);
    if (n <= 0) return;
    cpu_set_t set;
    CPU_ZERO(&set);
    for (long i = 0; i < n && i < CPU_SETSIZE; ++i) CPU_SET(i, &set);
    sched_setaffinity(0, sizeof(set), &set);  // 0 = this thread; errors ignored
#endif
}

std::mutex g_log_mutex;
std::string g_last_error;  // last error/warning logged by llama.cpp

ggml_log_level g_last_level = GGML_LOG_LEVEL_INFO;

void dz_log(ggml_log_level level, const char * text, void * /*user*/) {
    // DEBUG output (graph dumps etc.) is large and slows loading: drop it,
    // including its continuation lines.
    if (level == GGML_LOG_LEVEL_CONT) level = g_last_level;
    g_last_level = level;
    if (level == GGML_LOG_LEVEL_DEBUG) return;
    if (level == GGML_LOG_LEVEL_ERROR || level == GGML_LOG_LEVEL_WARN) {
        std::lock_guard<std::mutex> lock(g_log_mutex);
        g_last_error = text ? text : "";
    }
#if defined(__ANDROID__)
    int prio = ANDROID_LOG_INFO;
    if (level == GGML_LOG_LEVEL_ERROR) prio = ANDROID_LOG_ERROR;
    else if (level == GGML_LOG_LEVEL_WARN) prio = ANDROID_LOG_WARN;
    __android_log_print(prio, "dosenator_llm", "%s", text ? text : "");
#else
    if (level == GGML_LOG_LEVEL_ERROR || level == GGML_LOG_LEVEL_WARN) {
        fputs(text ? text : "", stderr);
    }
#endif
}

void set_err(char * err, int32_t err_len, const std::string & msg) {
    if (!err || err_len <= 0) return;
    std::string full = msg;
    {
        std::lock_guard<std::mutex> lock(g_log_mutex);
        if (!g_last_error.empty()) {
            full += ": ";
            full += g_last_error;
        }
    }
    const size_t n = std::min<size_t>(full.size(), (size_t) err_len - 1);
    memcpy(err, full.data(), n);
    err[n] = '\0';
}

std::string own_library_dir() {
#if !defined(_WIN32)
    Dl_info info;
    if (dladdr((void *) &dz_backend_init, &info) && info.dli_fname) {
        std::string p = info.dli_fname;
        const size_t slash = p.find_last_of('/');
        if (slash != std::string::npos) return p.substr(0, slash);
    }
#endif
    return "";
}

struct dz_handle {
    llama_model * model = nullptr;
    llama_context * ctx = nullptr;
    const llama_vocab * vocab = nullptr;
    llama_sampler * smpl = nullptr;
    llama_batch_ext * batch = nullptr;
    bool embedding = false;

    int32_t n_past = 0;
    llama_token pending = LLAMA_TOKEN_NULL;  // sampled but not yet evaluated
    std::atomic<bool> abort_flag{false};

    double t_prompt_ms = 0, t_gen_ms = 0;
    int32_t n_prompt = 0, n_gen = 0;
};

bool abort_cb(void * data) {
    return static_cast<dz_handle *>(data)->abort_flag.load(std::memory_order_relaxed);
}

std::vector<llama_token> tokenize(const llama_vocab * vocab, const char * text) {
    const int32_t len = (int32_t) strlen(text);
    int32_t n = -llama_tokenize(vocab, text, len, nullptr, 0, true, false);
    if (n <= 0) return {};
    std::vector<llama_token> toks(n);
    if (llama_tokenize(vocab, text, len, toks.data(), n, true, false) < 0) return {};
    return toks;
}

// Fill the batch with consecutive tokens starting at pos_0 (sequence 0).
void fill_batch(llama_batch_ext * batch, const llama_token * toks, int32_t n, llama_pos pos_0,
                bool all_outputs, bool last_output) {
    llama_batch_ext_clear(batch);
    for (int32_t i = 0; i < n; ++i) {
        const int32_t idx = llama_batch_ext_add_token(batch, 0, toks[i]);
        const llama_pos pos = pos_0 + i;
        llama_batch_ext_set_pos(batch, idx, &pos);
        if (all_outputs) llama_batch_ext_set_output_logits(batch, idx, true);
    }
    if (last_output && n > 0) llama_batch_ext_set_output_logits(batch, n - 1, true);
}

void clear_memory(llama_context * ctx) {
    llama_memory_t mem = llama_get_memory(ctx);
    if (mem) llama_memory_clear(mem, true);
}

}  // namespace

extern "C" {

void dz_backend_init(const char * lib_dir) {
    static std::once_flag once;
    std::call_once(once, [lib_dir]() {
        llama_log_set(dz_log, nullptr);
#if defined(DZ_BACKEND_DL)
        std::string dir = (lib_dir && *lib_dir) ? std::string(lib_dir) : own_library_dir();
        if (!dir.empty()) {
            ggml_backend_load_all_from_path(dir.c_str());
        } else {
            ggml_backend_load_all();
        }
#else
        (void) lib_dir;
#endif
        llama_backend_init();
    });
}

const char * dz_system_info(void) {
    return llama_print_system_info();
}

void * dz_load(const char * path, int32_t n_ctx, int32_t n_threads, int32_t embedding,
               char * err, int32_t err_len) {
    dz_backend_init(nullptr);
    {
        std::lock_guard<std::mutex> lock(g_log_mutex);
        g_last_error.clear();
    }

    llama_model_params mparams = llama_model_default_params();
    mparams.n_gpu_layers = 0;  // CPU only: portable across phones

    llama_model * model = llama_model_load_from_file(path, mparams);
    if (!model) {
        set_err(err, err_len, "Gagal memuat model GGUF");
        return nullptr;
    }

    auto * h = new dz_handle();
    h->model = model;
    h->vocab = llama_model_get_vocab(model);
    h->embedding = embedding != 0;

    llama_context_params cparams = llama_context_default_params();
    cparams.n_ctx = (uint32_t) std::max(512, n_ctx);
    cparams.n_batch = 512;
    cparams.n_ubatch = 512;
    cparams.n_seq_max = 1;
    cparams.n_threads = std::max(1, n_threads);
    cparams.n_threads_batch = std::max(1, n_threads);
    cparams.no_perf = true;
    cparams.abort_callback = abort_cb;
    cparams.abort_callback_data = h;
    if (h->embedding) {
        cparams.embeddings = true;
        cparams.n_ctx = 512;  // e5-style encoders: one passage per call
    }

    h->ctx = llama_init_from_model(model, cparams);
    if (!h->ctx) {
        set_err(err, err_len, "Gagal membuat konteks llama");
        llama_model_free(model);
        delete h;
        return nullptr;
    }
    h->batch = llama_batch_ext_init(h->ctx);
    return h;
}

void dz_free(void * handle) {
    auto * h = static_cast<dz_handle *>(handle);
    if (!h) return;
    if (h->smpl) llama_sampler_free(h->smpl);
    if (h->batch) llama_batch_ext_free(h->batch);
    if (h->ctx) llama_free(h->ctx);
    if (h->model) llama_model_free(h->model);
    delete h;
}

int32_t dz_info(void * handle, char * buf, int32_t buf_len) {
    auto * h = static_cast<dz_handle *>(handle);
    if (!h || !buf || buf_len <= 0) return -1;

    char arch[64] = {0}, name[128] = {0}, desc[128] = {0};
    llama_model_meta_val_str(h->model, "general.architecture", arch, sizeof(arch));
    llama_model_meta_val_str(h->model, "general.name", name, sizeof(name));
    llama_model_desc(h->model, desc, sizeof(desc));
    for (char * s : {arch, name, desc}) {  // keep the JSON valid
        for (char * c = s; *c; ++c) {
            if (*c == '"' || *c == '\\' || (unsigned char) *c < 0x20) *c = ' ';
        }
    }

    const int n = snprintf(
        buf, (size_t) buf_len,
        "{\"arch\":\"%s\",\"name\":\"%s\",\"desc\":\"%s\",\"n_params\":%llu,"
        "\"size_bytes\":%llu,\"n_embd\":%d,\"n_layer\":%d,\"n_vocab\":%d,"
        "\"n_ctx\":%u,\"state_bytes\":%llu,\"recurrent\":%s,\"embedding\":%s}",
        arch, name, desc, (unsigned long long) llama_model_n_params(h->model),
        (unsigned long long) llama_model_size(h->model), llama_model_n_embd(h->model),
        llama_model_n_layer(h->model), llama_vocab_n_tokens(h->vocab), llama_n_ctx(h->ctx),
        (unsigned long long) llama_state_get_size(h->ctx),
        llama_model_is_recurrent(h->model) ? "true" : "false", h->embedding ? "true" : "false");
    return (n < 0 || n >= buf_len) ? -1 : n;
}

int32_t dz_token_count(void * handle, const char * text) {
    auto * h = static_cast<dz_handle *>(handle);
    if (!h || !text) return -1;
    const int32_t n = -llama_tokenize(h->vocab, text, (int32_t) strlen(text), nullptr, 0, true, false);
    return std::max(0, n);
}

int32_t dz_begin(void * handle, const char * prompt, float temperature, float top_p, int32_t top_k,
                 float presence_penalty, float frequency_penalty, float repeat_penalty,
                 int32_t penalty_last_n, uint32_t seed) {
    auto * h = static_cast<dz_handle *>(handle);
    if (!h || !prompt || h->embedding) return DZ_ERROR;
    unpin_thread();

    h->abort_flag.store(false);
    h->pending = LLAMA_TOKEN_NULL;
    h->n_past = 0;
    h->t_prompt_ms = h->t_gen_ms = 0;
    h->n_prompt = h->n_gen = 0;

    // RWKV: forget the previous conversation by zeroing the recurrent state.
    clear_memory(h->ctx);

    if (h->smpl) llama_sampler_free(h->smpl);
    h->smpl = llama_sampler_chain_init(llama_sampler_chain_default_params());
    llama_sampler_chain_add(h->smpl, llama_sampler_init_penalties(llama_vocab_n_tokens(h->vocab),
                                                                  penalty_last_n, repeat_penalty,
                                                                  frequency_penalty, presence_penalty));
    if (temperature <= 0.0f) {
        llama_sampler_chain_add(h->smpl, llama_sampler_init_greedy());
    } else {
        if (top_k > 0) llama_sampler_chain_add(h->smpl, llama_sampler_init_top_k(top_k));
        llama_sampler_chain_add(h->smpl, llama_sampler_init_top_p(top_p, 1));
        llama_sampler_chain_add(h->smpl, llama_sampler_init_temp(temperature));
        llama_sampler_chain_add(h->smpl, llama_sampler_init_dist(seed));
    }

    std::vector<llama_token> toks = tokenize(h->vocab, prompt);
    if (toks.empty()) return DZ_ERROR;
    const int32_t n_ctx = (int32_t) llama_n_ctx(h->ctx);
    if ((int32_t) toks.size() >= n_ctx - 8) return DZ_CTX_FULL;

    // Prefill in chunks of n_batch; only the very last token needs logits.
    const int64_t t0 = ggml_time_us();
    const int32_t n_batch = (int32_t) llama_n_batch(h->ctx);
    for (int32_t off = 0; off < (int32_t) toks.size(); off += n_batch) {
        const int32_t n = std::min<int32_t>(n_batch, (int32_t) toks.size() - off);
        const bool last = off + n == (int32_t) toks.size();
        fill_batch(h->batch, toks.data() + off, n, h->n_past, false, last);
        const int32_t rc = llama_process(h->ctx, LLAMA_PROCESS_TYPE_DECODE, h->batch);
        if (rc == 2 || h->abort_flag.load()) return DZ_ABORTED;
        if (rc != 0) return DZ_ERROR;
        h->n_past += n;
    }
    h->t_prompt_ms = (ggml_time_us() - t0) / 1000.0;
    h->n_prompt = (int32_t) toks.size();
    return h->n_prompt;
}

int32_t dz_next(void * handle, char * buf, int32_t buf_len) {
    auto * h = static_cast<dz_handle *>(handle);
    if (!h || !h->smpl || h->embedding) return DZ_ERROR;
    if (h->abort_flag.load()) return DZ_ABORTED;
    unpin_thread();  // the Dart isolate may have moved to another thread

    const int64_t t0 = ggml_time_us();

    // Evaluate the token sampled in the previous call (lazy, so the token that
    // ends a generation is never evaluated for nothing).
    if (h->pending != LLAMA_TOKEN_NULL) {
        if (h->n_past >= (int32_t) llama_n_ctx(h->ctx) - 1) return DZ_CTX_FULL;
        fill_batch(h->batch, &h->pending, 1, h->n_past, true, false);
        const int32_t rc = llama_process(h->ctx, LLAMA_PROCESS_TYPE_DECODE, h->batch);
        if (rc == 2 || h->abort_flag.load()) return DZ_ABORTED;
        if (rc != 0) return DZ_ERROR;
        h->n_past += 1;
        h->pending = LLAMA_TOKEN_NULL;
    }

    const llama_token tok = llama_sampler_sample(h->smpl, h->ctx, -1);
    h->t_gen_ms += (ggml_time_us() - t0) / 1000.0;
    if (llama_vocab_is_eog(h->vocab, tok)) return DZ_EOG;

    h->pending = tok;
    h->n_gen += 1;

    const int32_t n = llama_token_to_piece(h->vocab, tok, buf, buf_len, 0, false);
    return n < 0 ? 0 : n;
}

void dz_cancel(void * handle) {
    auto * h = static_cast<dz_handle *>(handle);
    if (h) h->abort_flag.store(true);
}

void dz_stats(void * handle, double * out4) {
    auto * h = static_cast<dz_handle *>(handle);
    if (!h || !out4) return;
    out4[0] = h->t_prompt_ms;
    out4[1] = h->n_prompt;
    out4[2] = h->t_gen_ms;
    out4[3] = h->n_gen;
}

int32_t dz_embed(void * handle, const char * text, float * out, int32_t max_dim) {
    auto * h = static_cast<dz_handle *>(handle);
    if (!h || !text || !out || !h->embedding) return DZ_ERROR;
    unpin_thread();

    std::vector<llama_token> toks = tokenize(h->vocab, text);
    if (toks.empty()) return DZ_ERROR;
    int32_t limit = (int32_t) std::min(llama_n_batch(h->ctx), llama_n_ctx(h->ctx));
    const int32_t n_train = llama_model_n_ctx_train(h->model);
    if (n_train > 8) limit = std::min(limit, n_train - 2);  // e5/XLM-R: 512 positions
    if ((int32_t) toks.size() > limit) {
        // keep the trailing separator token the tokenizer appended
        const llama_token last = toks.back();
        toks.resize(limit);
        toks.back() = last;
    }

    clear_memory(h->ctx);
    fill_batch(h->batch, toks.data(), (int32_t) toks.size(), 0, true, false);
    if (llama_process(h->ctx, LLAMA_PROCESS_TYPE_DECODE, h->batch) < 0) return DZ_ERROR;

    const int32_t n_embd = llama_model_n_embd_out(h->model) > 0 ? llama_model_n_embd_out(h->model)
                                                                : llama_model_n_embd(h->model);
    const float * emb = nullptr;
    if (llama_pooling_type(h->ctx) == LLAMA_POOLING_TYPE_NONE) {
        emb = llama_get_embeddings_ith(h->ctx, -1);  // last token
    } else {
        emb = llama_get_embeddings_seq(h->ctx, 0);
    }
    if (!emb) return DZ_ERROR;

    const int32_t dim = std::min(n_embd, max_dim);
    double norm = 0.0;
    for (int32_t i = 0; i < dim; ++i) norm += (double) emb[i] * emb[i];
    const float inv = norm > 0 ? (float) (1.0 / std::sqrt(norm)) : 0.0f;
    for (int32_t i = 0; i < dim; ++i) out[i] = emb[i] * inv;
    return dim;
}

}  // extern "C"
