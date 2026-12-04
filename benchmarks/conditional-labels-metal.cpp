// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
// A prepared, borrowed view for a closed-domain Q8_0 experiment.
#include "kont_internal.h"
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstring>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <memory>
#include <stdexcept>
#include <vector>

using Clock = std::chrono::steady_clock;
using Ids = std::vector<int>;
using Values = std::vector<double>;
static double elapsed(Clock::time_point start) {
    return std::chrono::duration<double, std::milli>(Clock::now() - start).count();
}
static void require(bool ok, const char *message) {
    if (!ok) throw std::runtime_error(message);
}
static int index_of(const Ids& ids, int id) {
    auto it = std::find(ids.begin(), ids.end(), id);
    require(it != ids.end(), "ID outside prepared domain");
    return static_cast<int>(it - ids.begin());
}
struct Plan {
    Ids ids, anchors;
    std::array<int,4> retention{};
    std::vector<Ids> panels;  // indices into gathered values, original order
    explicit Plan(const char *path) {
        std::ifstream in(path);
        int n, count;
        require(bool(in >> n >> count) && n == 7 && count == 3, "unexpected fixture plan");
        Ids anchor_ids;
        for (int j = 0; j < n; ++j) {
            int id, root;
            require(bool(in >> id >> root) && id >= 0 && id < 151936 &&
                std::find(ids.begin(), ids.end(), id) == ids.end(), "bad gather");
            ids.push_back(id);
            anchor_ids.push_back(root);
        }
        for (int root : anchor_ids) anchors.push_back(index_of(ids, root));
        for (int j = 0; j < count; ++j) {
            int length;
            require(bool(in >> length) && length > 0 && length <= n, "bad panel size");
            Ids slots;
            for (int k = 0; k < length; ++k) {
                int id;
                require(bool(in >> id), "missing ID");
                auto slot = index_of(ids, id);
                require(slots.empty() || anchors[slot] == anchors[slots.front()], "cross-component panel");
                slots.push_back(slot);
            }
            panels.push_back(slots);
        }
        auto seen = std::array<bool,4>{};
        for (int& arm : retention) {
            require(bool(in >> arm) && arm >= 0 && arm < 4 && !seen[arm], "invalid retention plan");
            seen[arm] = true;
        }
        in >> std::ws;
        require(in.eof(), "trailing plan");
    }
};
struct Prepared {
    kont_model_t model;
    std::vector<uint8_t> owned;
    Prepared(const kont_model_t& source, const Ids& domain) : model(source) {
        auto& w = model.wt_tok_embed;
        require(model.tie_word_embeddings && model.wt_lm_head.data == w.data &&
            w.dtype == KONT_DTYPE_Q8_0 && w.cols % 32 == 0 &&
            w.rows == model.vocab_size && !w.scale_inv && w.data, "requires tied GGUF Q8_0");
        auto stride = size_t(w.cols / 32) * 34;
        require(w.byte_len == stride * w.rows, "unexpected Q8 layout");
        // The Metal no-copy wrapper may round a page-aligned allocation's length up.
        owned.resize(domain.size() * stride + 16384);
        for (size_t j = 0; j < domain.size(); ++j) {
            require(domain[j] >= 0 && unsigned(domain[j]) < w.rows, "original ID outside vocabulary");
            std::memcpy(owned.data() + j * stride,
                static_cast<const uint8_t*>(w.data) + size_t(domain[j]) * stride, stride);
        }
        w.data = owned.data();
        w.rows = model.vocab_size = static_cast<uint32_t>(domain.size());
        w.byte_len = domain.size() * stride;
        w.owned = 0;
        model.wt_lm_head = w;
    }
    Prepared(const Prepared&) = delete;
};
struct Runner {
    std::unique_ptr<kont_arena_t, decltype(&kont_arena_destroy)> arena;
    std::unique_ptr<kont_engine_t, decltype(&kont_engine_destroy)> engine;
    std::unique_ptr<kont_batch_ctx_t, decltype(&kont_batch_ctx_destroy)> batch;
    const kont_model_t& model;
    explicit Runner(const kont_model_t& m) :
        arena(kont_arena_create(16, kont_model_kv_block_bytes(&m)), kont_arena_destroy),
        engine(arena ? kont_engine_create("metal", &m, arena.get(), 1, 16) : nullptr, kont_engine_destroy),
        batch(kont_batch_ctx_create(&m, 1, 16), kont_batch_ctx_destroy), model(m) {
        require(engine && batch && std::strcmp(kont_engine_backend_name(engine.get()), "metal") == 0,
            "Metal producer unavailable");
    }
    const float *score(const Ids& input, double& final_ms, std::vector<float> *save = nullptr) {
        std::unique_ptr<kont_seq_t, decltype(&kont_seq_release_all)> seq(
            kont_seq_create(arena.get(), 1), kont_seq_release_all);
        require(bool(seq), "no sequence");
        for (size_t pos = 0; pos < input.size(); ++pos) {
            bool final = pos + 1 == input.size();
            auto start = Clock::now();
            kont_batch_reset(batch.get());
            if (final && save) kont_batch_set_layer_slice_plan(batch.get(), 0, model.n_layers,
                KONT_SLICE_ENTRY_EMBED | KONT_SLICE_EXIT_SAVE_X);
            require(kont_batch_push(batch.get(), seq.get(), pos, input[pos], nullptr) == 0 &&
                kont_engine_batch_exec(engine.get(), batch.get(), 1, final) == 1, "forward failed");
            if (final) final_ms = elapsed(start);
        }
        if (save) {
            require(batch->X, "missing final residual");
            save->assign(batch->X, batch->X + model.hidden_dim);
            return nullptr;
        }
        const float *row = kont_engine_batch_logits_ptr(engine.get(), 0);
        require(row != nullptr, "no completed row");
        return row;  // owned by the engine until its next execution
    }
};
static Ids encode(const kont_tokenizer_t *tok, const char *text) {
    Ids ids(16);
    int n = kont_tok_encode_into(tok, text, std::strlen(text), ids.data(), ids.size());
    require(n > 0 && n <= int(ids.size()), "tokenization failed");
    ids.resize(n);
    return ids;
}
static Values condition(const Values& scores, const std::vector<Ids>& panels) {
    Values out;
    for (const auto& panel : panels) {
        double mx = scores[panel[0]];
        for (auto k : panel) mx = std::max(mx, scores[k]);
        double sum = 0;
        auto begin = out.size();
        for (auto k : panel) {
            out.push_back(std::exp(scores[k] - mx));
            sum += out.back();
        }
        for (size_t k = begin; k < out.size(); ++k) out[k] /= sum;
    }
    return out;
}
// Error-free TwoDiff for finite binary32 inputs widened to binary64 (no fast-math).
static bool exact_difference(double a, double b, double& d) {
    d = a - b;
    const double bv = a - d;
    return (a - (d + bv)) + (bv - b) == 0.0;
}
static Values centered(const Values& scores, const Ids& anchors, bool& exact) {
    Values differences(scores.size());
    exact = true;
    for (size_t i = 0; i < scores.size(); ++i)
        exact &= exact_difference(scores[i], scores[anchors[i]], differences[i]);
    return exact ? differences : scores;  // fallback stays inside the trusted scorer
}
static Values gather(const float *row, const Ids& ids) {
    Values s;
    for (int id : ids) {
        require(std::isfinite(row[id]), "nonfinite selected score");
        s.push_back(row[id]);
    }
    return s;
}
extern "C" int label_replay_q8(const kont_model_t*, const float*, const int*, unsigned, float*);
static Values replay(const kont_model_t& m, const std::vector<float>& residual, const Ids& ids) {
    std::vector<float> raw(ids.size());
    require(label_replay_q8(&m, residual.data(), ids.data(), ids.size(), raw.data()), "Metal replay failed");
    return Values(raw.begin(), raw.end());
}
static void adaptive_labels(const kont_model_t& m, const kont_tokenizer_t *tok,
        const std::array<Ids,2>& inputs, Ids domain, const Plan& plan, Runner& dense) {
    Ids future = plan.ids;
    for (auto word : {" red", " yellow"}) {
        auto one = encode(tok, word);
        require(one.size() == 1 && std::find(domain.begin(),domain.end(),one[0]) == domain.end(),
            "follow-up must contain an unseen ID");
        domain.push_back(one[0]);
        future.push_back(one[0]);
    }
    auto setup = Clock::now();
    Prepared predeclared(m, domain);
    Runner known(predeclared.model);
    std::cout << "union_prepare_ms=" << elapsed(setup) << " future_ids=" << future.size()
        << " residual_bytes=" << m.hidden_dim * sizeof(float)
        << " full_row_bytes=" << m.vocab_size * sizeof(float) << "\n";
    std::array<Ids,2> pairs{{{future[7],plan.ids[0]}, {plan.ids[4],future[8]}}};
    auto choose = [&](const Values& first) {
        return condition(first, plan.panels).front() > 0.5 ? 0 : 1;
    };
    for (size_t p = 0; p < inputs.size(); ++p) {
        double final_ms;
        auto oracle = dense.score(inputs[p], final_ms);
        auto expected = gather(oracle, plan.ids);
        int branch = choose(expected);
        auto expected_late = gather(oracle, pairs[branch]);
        auto expected_answer = condition(expected_late, {{0,1}});
        std::cout << "prompt=" << p << " followup_ids=" << pairs[branch][0] << " " << pairs[branch][1]
            << " probabilities=" << expected_answer[0] << " " << expected_answer[1] << "\n";
        Ids mapped_input;
        for (int id : inputs[p]) mapped_input.push_back(index_of(domain,id));
        for (int trial = -1; trial < 9; ++trial) {
            for (int slot = 0; slot < 4; ++slot) {
                int arm = plan.retention[(trial + slot + 4) % 4];
                auto start = Clock::now();
                std::vector<float> held;
                Values first;
                if (arm == 3) {
                    dense.score(inputs[p], final_ms, &held);
                    first = replay(m,held,plan.ids);
                } else {
                    auto row = arm == 2 ? known.score(mapped_input,final_ms) : dense.score(inputs[p],final_ms);
                    if (arm == 1) held.assign(row, row + m.vocab_size);
                    if (arm == 2) {
                        for (int id : future) held.push_back(row[index_of(domain,id)]);
                        first.assign(held.begin(),held.begin() + plan.ids.size());
                    } else first = gather(row,plan.ids);
                }
                int observed = choose(first);
                const auto& ids = pairs[observed];
                auto followup = Clock::now();
                Values late;
                if (arm == 0) late = gather(dense.score(inputs[p],final_ms),ids);
                if (arm == 1) late = gather(held.data(),ids);
                if (arm == 2) for (int id : ids) late.push_back(held[index_of(future,id)]);
                if (arm == 3) late = replay(m,held,ids);
                auto answer = condition(late, {{0,1}});
                double second_ms = elapsed(followup);
                double total_ms = elapsed(start);
                if (observed != branch || first != expected || late != expected_late || answer != expected_answer) {
                    std::cerr << std::setprecision(15) << "arm=" << arm << " prompt=" << p
                        << " expected_branch=" << branch << " observed=" << observed;
                    for (size_t i = 0; i < first.size(); ++i) std::cerr << " first=" << first[i] << "/" << expected[i];
                    for (size_t i = 0; i < late.size(); ++i) std::cerr << " late=" << late[i] << "/" << expected_late[i];
                    std::cerr << "\n";
                    throw std::runtime_error("adaptive dense parity failed");
                }
                if (trial >= 0) std::cout << "adaptive," << p << "," << trial << ","
                    << std::array{"recompute","row","union","residual"}[arm] << ","
                    << second_ms << "," << total_ms << "\n";
            }
        }
    }
    Ids all(m.vocab_size);
    for (size_t i = 0; i < all.size(); ++i) all[i] = static_cast<int>(i);
    for (size_t p = 0; p < inputs.size(); ++p) {
        double final_ms;
        auto row = dense.score(inputs[p],final_ms);
        std::vector<float> expected(row,row + m.vocab_size);
        std::vector<float> held, actual(m.vocab_size);
        dense.score(inputs[p],final_ms,&held);
        auto other = dense.score(inputs[1-p],final_ms);
        require(std::memcmp(other,expected.data(),m.vocab_size * sizeof(float)) != 0, "stale-row control");
        require(label_replay_q8(&m,held.data(),all.data(),m.vocab_size,actual.data()) &&
            std::memcmp(actual.data(),expected.data(),m.vocab_size * sizeof(float)) == 0,
            "full vocabulary replay or retained lifetime mismatch");
        std::cout << "overwritten_slot_full_replay prompt=" << p << " exact_f32=" << actual.size() << "\n";
    }
}
static void run(const char *model_path, const char *tokenizer, const char *plan_path, bool adaptive) {
    Plan plan(plan_path);
    std::unique_ptr<kont_tokenizer_t, decltype(&kont_tok_destroy)> tok(kont_tok_load(tokenizer), kont_tok_destroy);
    require(bool(tok), "no tokenizer");
    std::vector<std::vector<const char*>> words{{" blue"," green"," white"},{" white"," gray"," black"},{" yes"," no"}};
    for (size_t i = 0; i < words.size(); ++i) {
        require(words[i].size() == plan.panels[i].size(), "observer length mismatch");
        for (size_t j = 0; j < words[i].size(); ++j)
            require(encode(tok.get(), words[i][j]) == Ids{plan.ids[plan.panels[i][j]]}, "label mismatch");
    }
    std::array<Ids,2> inputs{encode(tok.get(),"Sky color:"), encode(tok.get(),"Snow color:")};
    Ids domain = plan.ids;
    for (const auto& input : inputs) {
        require(input.size() == 3, "unexpected prompt length");
        for (int id : input)
            if (std::find(domain.begin(), domain.end(), id) == domain.end()) domain.push_back(id);
    }
    auto mapped = [&](const Ids& ids) {
        Ids out;
        for (int id : ids) out.push_back(index_of(domain, id));
        return out;
    };
    bool rejected = false;
    try { (void)mapped({-1}); } catch (const std::runtime_error&) { rejected = true; }
    require(rejected, "uncovered input admitted");
    bool exact;
    auto tiny = centered({std::ldexp(1.,100), 1., 2.}, {0,0,0}, exact);
    require(!exact && tiny[1] == 1 && tiny[2] == 2, "inexact coordinates accepted");
    auto tie = centered({4,4,-7,-7}, {0,0,2,2}, exact);
    require(exact && condition(tie, {{1,0},{3,2}}) == Values(4,0.5), "tie or order mismatch");

    auto start = Clock::now();
    std::unique_ptr<kont_model_t, decltype(&kont_model_destroy)> model(
        kont_model_load(model_path,"gguf","auto",16), kont_model_destroy);
    require(model && model->vocab_size == 151936, "wrong model");
    auto load_ms = elapsed(start);
    start = Clock::now();
    Runner dense(*model);
    auto dense_ms = elapsed(start);
    if (adaptive) {
        adaptive_labels(*model, tok.get(), inputs, domain, plan, dense);
        return;
    }
    start = Clock::now();
    Prepared view(*model, domain);
    auto pack_ms = elapsed(start);
    Runner slim(view.model);
    auto prepare_ms = elapsed(start);
    std::cout << std::setprecision(10) << "load_ms=" << load_ms << " dense_setup_ms=" << dense_ms
        << " pack_ms=" << pack_ms << " view_setup_including_pack_ms=" << prepare_ms
        << " V=" << model->vocab_size << " physical_rows=" << domain.size()
        << " packed_bytes=" << view.model.wt_lm_head.byte_len << "\n";
    Ids small_ids = mapped(plan.ids);
    for (size_t p = 0; p < inputs.size(); ++p) {
        auto small_input = mapped(inputs[p]);
        double final_ms;
        auto baseline = gather(dense.score(inputs[p], final_ms), plan.ids);
        auto reference = condition(baseline, plan.panels);
        std::cout << "prompt=" << p << " ids=";
        for (auto id : inputs[p]) std::cout << id << " ";
        std::cout << "probabilities=";
        for (double v : reference) std::cout << v << " ";
        std::cout << "\n";
        for (int trial = -1; trial < 9; ++trial) {
            for (int slot = 0; slot < 3; ++slot) {
                int arm = (trial + slot + 3) % 3;
                start = Clock::now();
                auto row = arm == 2 ? slim.score(small_input, final_ms) : dense.score(inputs[p], final_ms);
                Values raw = gather(row, arm == 2 ? small_ids : plan.ids);
                Values scores = raw;
                if (arm == 0) {
                    const double mx = *std::max_element(row, row + model->vocab_size);
                    double sum = 0;
                    for (size_t i = 0; i < model->vocab_size; ++i) sum += std::exp(row[i] - mx);
                    auto lse = mx + std::log(sum);
                    for (auto& v : scores) v -= lse;
                }
                if (arm == 2) scores = centered(raw, plan.anchors, exact);
                auto result = condition(scores, plan.panels);
                auto total_ms = elapsed(start);
                require(std::memcmp(raw.data(), baseline.data(), raw.size() * sizeof(double)) == 0,
                    "selected logit bit pattern differs");
                for (size_t i = 0; i < result.size(); ++i)
                    require(std::isfinite(result[i]) && std::abs(result[i] - reference[i]) <= 1e-12,
                        "conditional answer mismatch");
                if (arm == 2) require(exact, "real rows needed direct fallback");
                if (trial >= 0) std::cout << "label," << p << "," << trial << ","
                    << std::array{"normalized","direct","selected"}[arm] << ","
                    << final_ms << "," << total_ms << "\n";
            }
        }
    }
}
int main(int argc, char **argv) {
    if (argc != 4 && !(argc == 5 && std::strcmp(argv[4],"adaptive") == 0)) return 2;
    try { run(argv[1], argv[2], argv[3], argc == 5); }
    catch (const std::exception& e) { std::cerr << e.what() << "\n"; return 1; }
}
