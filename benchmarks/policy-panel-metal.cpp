// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
// Same producer and retained row on all arms. Only the decision algorithm changes.
#include "kont_abi.h"
#include "mtl_rt.h"
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>

using Clock = std::chrono::steady_clock;
static double ms(Clock::time_point start) {
    return std::chrono::duration<double, std::milli>(Clock::now() - start).count();
}

struct Producer {
    kont_model_t *model;
    kont_arena_t *arena;
    kont_engine_t *engine;
    kont_batch_ctx_t *batch;

    explicit Producer(const char *path) {
        model = kont_model_load(path, "gguf", "auto", 16);
        if (!model) throw std::runtime_error("GGUF load failed");
        arena = kont_arena_create(16, kont_model_kv_block_bytes(model));
        engine = arena ? kont_engine_create("metal", model, arena, 1, 16) : nullptr;
        batch = kont_batch_ctx_create(model, 1, 16);
        if (!engine || !batch || std::strcmp(kont_engine_backend_name(engine), "metal"))
            throw std::runtime_error("Metal producer unavailable");
    }
    void forward(float *dst, std::size_t n) {
        auto *seq = kont_seq_create(arena, 1);
        kont_batch_reset(batch);
        if (!seq || kont_batch_push(batch, seq, 0, 9707, nullptr) < 0 ||
            kont_engine_batch_exec(engine, batch, 1, 1) != 1)
            throw std::runtime_error("forward failed");
        auto *src = kont_engine_batch_logits_ptr(engine, 0);
        if (!src) throw std::runtime_error("no completed logit row");
        std::memcpy(dst, src, n * sizeof(float));
        kont_seq_release_all(seq);
    }
    ~Producer() {
        kont_batch_ctx_destroy(batch);
        kont_engine_destroy(engine);
        kont_arena_destroy(arena);
        kont_model_destroy(model);
    }
};

struct Edit { int id; float delta; };
struct Pick { float score; int id; };
static bool better(Pick a, Pick b) {
    return a.score > b.score || (a.score == b.score && a.id < b.id);
}

static std::array<Pick, 2> top_two(const float *row, int n) {
    std::array<Pick, 2> best{{{-INFINITY, n}, {-INFINITY, n}}};
    for (int i = 0; i < n; ++i) {
        Pick p{row[i], i};
        if (!std::isfinite(p.score)) throw std::runtime_error("unqualified row");
        if (better(p, best[0])) { best[1] = best[0]; best[0] = p; }
        else if (better(p, best[1])) best[1] = p;
    }
    return best;
}

static void shared(const float *row, int n, const std::vector<Edit>& edits, std::vector<int>& out) {
    auto best = top_two(row, n);
    for (std::size_t i = 0; i < edits.size(); ++i) {
        auto e = edits[i];
        Pick untouched = e.id == best[0].id ? best[1] : best[0];
        Pick changed{row[e.id] + e.delta, e.id};
        out[i] = better(changed, untouched) ? changed.id : untouched.id;
    }
}

// Same ABI and grid as Window::sample_run on the original strata Metal backend.
// Grant a pool of preallocated bias vectors, patch only the old and new IDs and
// pre-encode the host descriptors. Grouped additionally shares one submission per 16.
struct SampArgs {
    uint32_t vocab, parts = 64, k = 1, hist = 0, pen = 0, keep = 1, flags = 3;
    float top_p = 1, min_p = 0, inv_t = 1, rep = 1, freq = 0, pres = 0;
    uint32_t seed_lo = 0, seed_hi = 0, ctr_lo = 0, ctr_hi = 0;
};
struct Dense {
    static constexpr int slots = 16;
    mtl::Context cx;
    mtl::Buffer row, biases, history, values, ids, output;
    mtl::Pipeline part, pick;
    std::array<int, slots> old{};
    std::vector<mtl::Dispatch> graph;
    std::vector<std::vector<mtl::Dispatch>> solo;
    int n;

    explicit Dense(int vocab) : n(vocab) {
        if (n < 1025 || n > 64 * 4096)
            throw std::runtime_error("unqualified vocabulary");
        auto lib = cx.compile({"sample.metal"}, "#define NO_GGML_COMMON 1\n");
        part = cx.pipeline(lib, "samp_part");
        pick = cx.pipeline(lib, "samp_pick");
        row = cx.alloc(4 * n);
        biases = cx.alloc(4ull * n * slots);
        history = cx.alloc(16);
        values = cx.alloc(4 * 64 * slots);
        ids = cx.alloc(4 * 64 * slots);
        output = cx.alloc(4 * slots);
        std::memset(biases.ptr, 0, biases.bytes);
        SampArgs args{static_cast<uint32_t>(n)};
        for (int i = 0; i < slots; ++i) {
            mtl::Dispatch a, b;
            a.p = &part;
            a.args = {mtl::Arg::B(row), mtl::Arg::B(biases, 4ull * i * n), mtl::Arg::B(history),
                      mtl::Arg::B(values, 256 * i), mtl::Arg::B(ids, 256 * i), mtl::Arg::V(args)};
            a.grid[0] = 64;
            a.tg[0] = 256;
            b.p = &pick;
            b.args = {mtl::Arg::B(values, 256 * i), mtl::Arg::B(ids, 256 * i),
                      mtl::Arg::B(output, 4 * i), mtl::Arg::V(args)};
            b.tg[0] = 256;
            solo.push_back({a,b});
            graph.push_back(a);
            graph.push_back(b);
        }
    }
    void run(const std::vector<Edit>& edits, std::vector<int>& out, bool grouped) {
        for (std::size_t base = 0; base < edits.size(); base += slots) {
            int count = std::min<std::size_t>(slots, edits.size() - base);
            for (int j = 0; j < count; ++j) {
                auto *bias = biases.as<float>() + j * n;
                auto e = edits[base + j];
                bias[old[j]] = 0;
                old[j] = e.id;
                bias[e.id] = e.delta;
            }
            if (grouped) cx.run_graph(graph, 2 * count);
            else for (int j = 0; j < count; ++j) cx.run_graph(solo[j]);
            std::copy_n(output.as<int>(), count, out.begin() + base);
        }
    }
};

// Adversarial rows exercise a promoted lower-ID tie, binary32 rounding,
// editing the original winner, and a true ban even across a score gap >100.
static void check_boundaries(Dense& gpu) {
    auto *row = gpu.row.as<float>();
    std::fill_n(row, gpu.n, -128.f);
    row[1] = row[2] = 1.f;
    row[0] = 0.f;
    std::vector<Edit> edits{{0, 1.f}, {1, -INFINITY}, {2, 0x1p-24f}, {1, -1.f}};
    std::vector<int> out(edits.size());
    auto check = [&](const std::vector<int>& expected) {
        shared(row, gpu.n, edits, out);
        if (out != expected) throw std::runtime_error("shared boundary mismatch");
        gpu.run(edits, out, true);
        if (out != expected) throw std::runtime_error("Metal boundary mismatch");
    };
    check({0, 2, 1, 2});
    row[1] = 250.f;
    check({1, 2, 1, 1});
}

// Query the least allowed integer bias that makes each target win. The two
// sentinels bracket the domain; neither value is sent to the sampler.
static std::vector<int> thresholds(Dense& gpu, int count, bool use_summary) {
    const auto *row = gpu.row.as<float>();
    std::array<Pick, 2> best{};
    if (use_summary) best = top_two(row, gpu.n);
    std::vector<int> low(count, -100), high(count, 101);
    std::vector<Edit> pending;
    pending.reserve(count);
    for (;;) {
        pending.clear();
        for (int id = 0; id < count; ++id) {
            if (high[id] - low[id] > 1)
                pending.push_back({id, float((high[id] + low[id]) / 2)});
        }
        if (pending.empty()) return high;
        std::vector<int> winners(pending.size());
        if (use_summary) {
            for (std::size_t i = 0; i < pending.size(); ++i) {
                auto [id, delta] = pending[i];
                auto rival = id == best[0].id ? best[1] : best[0];
                winners[i] = better({row[id] + delta, id}, rival) ? id : rival.id;
            }
        } else gpu.run(pending, winners, true);
        for (std::size_t i = 0; i < pending.size(); ++i) {
            auto [id, delta] = pending[i];
            (winners[i] == id ? high[id] : low[id]) = int(delta);
        }
    }
}

static void check_thresholds(const float *row, int n, const std::vector<int>& result) {
    for (int id = 0; id < int(result.size()); ++id) {
        int threshold = result[id];
        if (threshold < -99 || threshold > 101) throw std::runtime_error("invalid threshold");
        for (int delta : {threshold - 1, threshold}) {
            if (delta < -99 || delta > 100) continue;
            Pick winner{-INFINITY, n};
            for (int j = 0; j < n; ++j) {
                Pick x{row[j] + (j == id ? float(delta) : 0.f), j};
                if (better(x, winner)) winner = x;
            }
            if ((winner.id == id) != (delta == threshold))
                throw std::runtime_error("dense threshold boundary mismatch");
        }
    }
}

// The gap predicts an integer threshold. Binary32 comparison of the two
// boundary points certifies it, including at a tie or either domain endpoint.
static int direct_threshold(Pick target, Pick rival, int& fallbacks) {
    auto wins = [&](int bias) {
        return better({target.score + float(bias), target.id}, rival);
    };
    double gap = std::ceil(double(rival.score) - double(target.score));
    int guess = int(std::clamp(gap, -99.0, 101.0));
    if (guess <= 100 && !wins(guess)) ++guess;
    if ((guess == 101 || wins(guess)) && (guess == -99 || !wins(guess - 1)))
        return guess;
    ++fallbacks;
    int low = -100, high = 101;
    while (high - low > 1) {
        int mid = (low + high) / 2;
        if (wins(mid)) high = mid;
        else low = mid;
    }
    return high;
}

static std::vector<int> direct_report(const float* row, int n, int count, int& fallbacks) {
    auto best = top_two(row, n);
    std::vector<int> result(count);
    for (int id = 0; id < count; ++id)
        result[id] = direct_threshold({row[id], id}, best[id == best[0].id ? 1 : 0], fallbacks);
    return result;
}

static void check_direct_thresholds() {
    const float levels[] = {-0x1p32f, -101.f, -100.f, -99.f, -1.f, -0.f, 0.f,
                            0x1p-24f, 1.f, std::nextafter(1.f, 2.f), 100.f, 101.f, 0x1p32f};
    int fallbacks = 0;
    for (float a : levels) {
        for (float b : levels) {
            float row[] = {a, b};
            auto result = direct_report(row, 2, 2, fallbacks);
            check_thresholds(row, 2, result);
        }
    }
    if (!fallbacks) throw std::runtime_error("large-ULP control did not reach fallback");
}

// Independent post-timing oracle for all point queries. Scan every OTHER
// vocabulary entry to find each target's rival, then compare at all 200 biases.
static std::string observation_bits(const float* row, int n, int count) {
    std::string bits;
    bits.reserve(count * 200);
    for (int id = 0; id < count; ++id) {
        Pick rival{-INFINITY, n};
        for (int j = 0; j < n; ++j)
            if (j != id && better({row[j], j}, rival)) rival = {row[j], j};
        for (int delta = -99; delta <= 100; ++delta)
            bits += better({row[id] + float(delta), id}, rival) ? '1' : '0';
    }
    return bits;
}

// Persistent local transport for the Gerbil delivery experiment. Both direct
// and planned requests use exactly the same copied row and direct_report kernel.
static void serve_reports(Producer& producer, Dense& gpu, const std::vector<float>& original) {
    check_direct_thresholds();
    int expected_fallbacks = 0;
    auto expected = direct_report(original.data(), gpu.n, 1024, expected_fallbacks);
    check_thresholds(original.data(), gpu.n, expected);
    std::printf("(ready %d %d (", gpu.n, expected_fallbacks);
    for (int value : expected) std::printf(" %d", value);
    std::puts("))");
    std::fflush(stdout);
    int descriptor, mode, count;
    while (std::scanf("%d", &descriptor) == 1 && descriptor != 0) {
        if (descriptor < 0 || std::scanf("%d%d", &mode, &count) != 2 ||
            (mode < 0 || mode > 2) || count < 1 || count > 1024)
            throw std::runtime_error("invalid report request");
        if (mode == 2) {
            auto oracle = observation_bits(original.data(), gpu.n, count);
            std::printf("(%d \"%s\")\n", descriptor, oracle.c_str());
            std::fflush(stdout);
            continue;
        }
        auto start = Clock::now();
        auto *row = gpu.row.as<float>();
        producer.forward(row, gpu.n);
        int fallbacks = 0;
        auto values = mode == 0 ? thresholds(gpu, count, false)
                                : direct_report(row, gpu.n, count, fallbacks);
        double elapsed = ms(start);
        if (std::memcmp(original.data(), row, 4ull * gpu.n) ||
            !std::equal(values.begin(), values.end(), expected.begin()))
            throw std::runtime_error("captured row or thresholds differ from dense oracle");
        std::printf("(%d %.6f (", descriptor, elapsed);
        for (int value : values) std::printf(" %d", value);
        std::puts("))");
        std::fflush(stdout);
    }
}

static void measure_thresholds(Producer& producer, Dense& gpu, const std::vector<float>& original) {
    for (int count : {1, 16, 64, 256, 1024}) {
        auto expected = thresholds(gpu, count, true);
        check_thresholds(original.data(), gpu.n, expected);
        std::printf("thresholds=%d distinct_answers=%zu unreachable=%zu\n", count,
                    std::set<int>(expected.begin(), expected.end()).size(),
                    std::size_t(std::count(expected.begin(), expected.end(), 101)));
        for (int trial = -1; trial < 9; ++trial) {
            for (int slot = 0; slot < 2; ++slot) {
                bool use_summary = (trial + slot + 2) % 2 != 0;
                auto start = Clock::now();
                producer.forward(gpu.row.as<float>(), gpu.n);
                double forward = ms(start);
                auto result = thresholds(gpu, count, use_summary);
                double total = ms(start);
                if (result != expected || std::memcmp(original.data(), gpu.row.ptr, 4ull * gpu.n))
                    throw std::runtime_error("adaptive answer or row mismatch");
                if (trial >= 0) std::printf("%d,%d,%s,%.6f,%.6f\n", count, trial,
                    use_summary ? "threshold-shared" : "threshold-group16", forward, total);
            }
        }
    }
}

int main(int argc, char **argv) {
    if (argc != 2 && !(argc == 3 && (std::strcmp(argv[2], "thresholds") == 0 ||
                                      std::strcmp(argv[2], "report-worker") == 0))) return 2;
    try {
        Producer producer(argv[1]);
        int n = kont_model_vocab_size(producer.model);
        Dense gpu(n);
        check_boundaries(gpu);
        auto *row = gpu.row.as<float>();
        producer.forward(row, n);
        const auto best = top_two(row, n);
        std::vector<float> original(row, row + n);
        if (argc == 3 && std::strcmp(argv[2], "report-worker") == 0) {
            serve_reports(producer, gpu, original);
            return 0;
        }
        std::printf("device=%s vocab=%d input=9707 top=%d runner_up=%d\n",
                    gpu.cx.device_name().c_str(), n, best[0].id, best[1].id);
        if (argc == 3) {
            measure_thresholds(producer, gpu, original);
            return 0;
        }
        for (int count : {1, 16, 64, 256, 1024}) {
            std::vector<Edit> edits;
            edits.push_back({best[0].id, -INFINITY}); // ban the unedited winner
            for (int id = 0; int(edits.size()) < count; ++id) {
                if (id == best[0].id) continue;
                // A promotion, a weaker nudge, and an exclusion in each group of three.
                float delta = id % 3 == 0 ? 64.f : (id % 3 == 1 ? 4.f : -INFINITY);
                edits.push_back({id, delta});
            }
            // Independent scalar dense oracle. Every arm must match every token.
            std::vector<int> expected(count), out(count);
            for (int p = 0; p < count; ++p) {
                Pick winner{-INFINITY, n};
                for (int id = 0; id < n; ++id) {
                    Pick x{row[id] + (edits[p].id == id ? edits[p].delta : 0.f), id};
                    if (better(x, winner)) winner = x;
                }
                expected[p] = winner.id;
            }
            std::printf("panel=%d distinct_outputs=%zu\n", count,
                        std::set<int>(expected.begin(), expected.end()).size());
            for (int trial = -1; trial < 9; ++trial) {
                for (int slot = 0; slot < 3; ++slot) {
                    int arm = (slot + trial + 3) % 3;
                    auto start = Clock::now();
                    producer.forward(row, n);
                    double forward = ms(start);
                    if (arm == 2) shared(row, n, edits, out);
                    else gpu.run(edits, out, arm == 1);
                    double total = ms(start);
                    if (out != expected || std::memcmp(original.data(), row, 4ull * n))
                        throw std::runtime_error("output or row mismatch");
                    if (trial >= 0) std::printf("%d,%d,%s,%.6f,%.6f\n", count, trial,
                        arm == 0 ? "slot" : (arm == 1 ? "group16" : "shared"), forward, total);
                }
            }
        }
    } catch (const std::exception& e) {
        std::fprintf(stderr, "policy panel: %s\n", e.what());
        return 1;
    }
}
