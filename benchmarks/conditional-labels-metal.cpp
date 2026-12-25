// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
// A prepared, borrowed view for a closed-domain Q8_0 experiment.
#include "kont_internal.h"
#include "position-panel.h"
#include "first-layout.h"
#include <algorithm>
#include <array>
#include <bit>
#include <chrono>
#include <cmath>
#include <cstring>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <memory>
#include <stdexcept>
#include <unordered_map>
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
struct TeacherRow { int producer; Ids ids; };
using TeacherRows = std::array<TeacherRow,9>;
struct Plan {
    std::array<TeacherRows,3> teacher{};
    Ids ids, anchors;
    std::array<int,4> retention{};
    PositionLayout positions{};
    std::vector<Ids> panels;  // indices into gathered values, original order
    explicit Plan(const char *path, bool with_positions, bool teacher_rows) {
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
        if (with_positions) {
            std::array<bool,POSITION_COUNT> assigned{};
            for (int& owner : positions.owners) {
                require(bool(in >> owner) && owner >= 0 && owner < POSITION_COUNT && !assigned[owner],
                        "invalid owner permutation");
                assigned[owner] = true;
            }
            for (int nready=0; nready<=POSITION_COUNT; ++nready) {
                int& action = positions.readiness[nready];
                require(bool(in >> action) && (action == 0 ? nready == 0 :
                    (action == 1 ? nready > 0 : action == 2 && nready == POSITION_COUNT)),
                    "unsafe readiness plan");
            }
            for (auto& layout : positions.ids) for (int& id : layout)
                require(bool(in >> id) && id >= 0 && id < 151936, "invalid position label");
        }
        if (teacher_rows) {
            for (auto& shape : teacher) for (int p=0; p<int(shape.size()); ++p) {
                auto& row = shape[p];
                int count;
                require(bool(in >> row.producer >> count) && row.producer==p-1 &&
                        count>=0 && count<=64 && (p>0 || count==0),"invalid causal teacher row");
                row.ids.resize(count);
                for (int& id : row.ids)
                    require(bool(in >> id) && id>=0 && id<151936,"invalid teacher ID");
            }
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
    explicit Runner(const kont_model_t& m, unsigned width = 1) :
        arena(kont_arena_create(16, kont_model_kv_block_bytes(&m)), kont_arena_destroy),
        engine(arena ? kont_engine_create("metal", &m, arena.get(), width, 16) : nullptr, kont_engine_destroy),
        batch(kont_batch_ctx_create(&m, width, 16), kont_batch_ctx_destroy), model(m) {
        require(engine && batch && std::strcmp(kont_engine_backend_name(engine.get()), "metal") == 0,
            "Metal producer unavailable");
    }
    const float *score(const Ids& input, double& final_ms, std::vector<float> *save = nullptr, bool also_logits = false) {
        std::unique_ptr<kont_seq_t, decltype(&kont_seq_release_all)> seq(
            kont_seq_create(arena.get(), 1), kont_seq_release_all);
        require(bool(seq), "no sequence");
        for (size_t pos = 0; pos < input.size(); ++pos) {
            bool final = pos + 1 == input.size();
            auto start = Clock::now();
            kont_batch_reset(batch.get());
            if (final && save) kont_batch_set_layer_slice_plan(batch.get(), 0, model.n_layers,
                KONT_SLICE_ENTRY_EMBED | KONT_SLICE_EXIT_SAVE_X | (also_logits ? KONT_SLICE_EXIT_LOGITS : 0));
            require(kont_batch_push(batch.get(), seq.get(), pos, input[pos], nullptr) == 0 &&
                kont_engine_batch_exec(engine.get(), batch.get(), 1, final) == 1, "forward failed");
            if (final) final_ms = elapsed(start);
        }
        if (save) {
            require(batch->X, "missing final residual");
            save->assign(batch->X, batch->X + model.hidden_dim);
            if (!also_logits) return nullptr;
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
extern "C" void *label_head_open(const kont_model_t*);
extern "C" void label_head_close(void*);
extern "C" const float *label_head_range(void*, const float*, unsigned, unsigned);

static double log_partition(const float *row, size_t n) {
    double mx = *std::max_element(row, row + n);
    double sum = 0;
    for (size_t i = 0; i < n; ++i) sum += std::exp(double(row[i]) - mx);
    double z = mx + std::log(sum);
    require(std::isfinite(z), "invalid full-vocabulary normalizer");
    return z;
}
enum class TeacherArm { dense, selective, unionRead };
using TeacherAnswers = std::array<Values,9>;
struct TeacherResult {
    TeacherAnswers raw, global;
    unsigned headRows = 0, gathered = 0;
    double ms = 0;
};

static TeacherResult score_teacher(Runner& runner, const Ids& input, const TeacherRows& wanted,
                                   TeacherArm arm) {
    TeacherResult result;
    auto start = Clock::now();
    std::unique_ptr<kont_seq_t, decltype(&kont_seq_release_all)> seq(
        kont_seq_create(runner.arena.get(),1),kont_seq_release_all);
    require(bool(seq),"teacher sequence unavailable");
    Ids unique;
    std::unordered_map<int,size_t> slots;
    std::array<std::vector<size_t>,9> columns;
    kont_batch_reset(runner.batch.get());
    for (size_t target=1; target<input.size(); ++target) {
        int producer = wanted[target].producer;
        const auto& ids = wanted[target].ids;
        require(kont_batch_push_ex(runner.batch.get(),seq.get(),producer,input[producer],nullptr,
                                   !ids.empty())==producer,"teacher batch row rejected");
        if (arm==TeacherArm::dense || !ids.empty()) ++result.headRows;
        if (arm==TeacherArm::unionRead) {
            for (int id : ids) {
                auto [it,added] = slots.emplace(id,unique.size());
                if (added) unique.push_back(id);
                columns[target].push_back(it->second);
            }
        }
    }
    int count = int(input.size())-1;
    require(kont_engine_batch_exec(runner.engine.get(),runner.batch.get(),1,
                                   arm==TeacherArm::dense ? 1 : 2)==count,"teacher prefill failed");
    for (size_t target=1; target<input.size(); ++target) {
        const auto& ids = wanted[target].ids;
        if (ids.empty()) continue;
        const float* row = kont_engine_batch_logits_ptr(runner.engine.get(),wanted[target].producer);
        require(row!=nullptr,"missing teacher row");
        double z = log_partition(row,runner.model.vocab_size);
        auto& raw = result.raw[target];
        if (arm==TeacherArm::unionRead) {
            auto rectangle = gather(row,unique);
            for (auto col : columns[target]) raw.push_back(rectangle[col]);
            result.gathered += unique.size();
        } else {
            raw = gather(row,ids);
            result.gathered += ids.size();
        }
        for (double value : raw) result.global[target].push_back(value-z);
    }
    seq.reset();
    result.ms = elapsed(start);
    return result;
}

static void teacher_study(const kont_model_t& model, const kont_tokenizer_t* tok,
                          const Plan& plan, Runner& scalar) {
    Runner wave(model,8);
    const char* shapes[] = {"fixed","ragged","disjoint"};
    const char* arms[] = {"dense","selective","union-read"};
    bool qualified = true;
    std::cout << std::setprecision(10);
    for (auto text : {"The capital of France is Paris and the river flows nearby.",
                      "One small boat crossed the lake as the morning light changed."}) {
        auto input = encode(tok,text);
        require(input.size()>=9,"teacher trajectory too short");
        input.resize(9);
        std::array<std::vector<float>,9> oracle;
        std::array<double,9> partitions{};
        for (size_t target=1; target<input.size(); ++target) {
            double ms;
            auto row = scalar.score(Ids(input.begin(),input.begin()+target),ms);
            oracle[target].assign(row,row+model.vocab_size);
            partitions[target]=log_partition(row,model.vocab_size);
        }
        const auto& witness=oracle[3];
        auto rank=1+std::count_if(witness.begin(),witness.end(),[&](float v) { return v>witness[5000]; });
        require(rank>5 && witness[5000]!=oracle[4][5000] && partitions[3]!=partitions[4],
                "vacuous rank, causal offset or partition control");
        std::cout << "teacher-control," << input.front() << "," << rank << "\n";
        for (size_t shape=0; shape<plan.teacher.size(); ++shape) {
            const auto& wanted = plan.teacher[shape];
            for (int trial=-1; trial<15; ++trial) for (int turn=0; turn<3; ++turn) {
                int arm = (trial+turn+3)%3;
                auto result=score_teacher(wave,input,wanted,TeacherArm(arm));
                unsigned n=0, rawMismatch=0, probMismatch=0;
                double maxRaw=0, maxProb=0;
                for (size_t p=0; p<wanted.size(); ++p) {
                    const auto& ids=wanted[p].ids;
                    require(result.raw[p].size()==ids.size() && result.global[p].size()==ids.size(),
                            "ragged answer has wrong shape");
                    for (size_t j=0; j<ids.size(); ++j) {
                        double ref=oracle[p][ids[j]], lp=ref-partitions[p];
                        double actual=result.raw[p][j], actualLp=result.global[p][j];
                        ++n;
                        rawMismatch += std::bit_cast<uint32_t>(float(actual))!=std::bit_cast<uint32_t>(float(ref));
                        probMismatch += std::bit_cast<uint64_t>(actualLp)!=std::bit_cast<uint64_t>(lp);
                        maxRaw=std::max(maxRaw,std::abs(actual-ref));
                        maxProb=std::max(maxProb,std::abs(actualLp-lp));
                    }
                }
                qualified = qualified && rawMismatch==0 && probMismatch==0;
                if (trial>=0) std::cout << "teacher," << input.front() << "," << shapes[shape] << ","
                    << trial << "," << arms[arm] << "," << result.ms << "," << result.headRows << ","
                    << result.gathered << "," << n << "," << rawMismatch << "," << probMismatch << ","
                    << maxRaw << "," << maxProb << "\n";
            }
        }
    }
    require(qualified,"one or more teacher plans failed the independent prefix oracle");
}

enum class GlobalArm { row, known, eager, lazy };
static const std::array<const char*,4> global_names{"row","known","eager","lazy"};

static void global_scores(const kont_model_t& m, const std::array<Ids,2>& inputs,
                          Ids labels, Runner& dense) {
    // The eighth label is the leading-space 'red' token from the first observer.
    labels.push_back(2518);
    const size_t v = m.vocab_size;
    auto start = Clock::now();
    std::unique_ptr<void, decltype(&label_head_close)> ws(label_head_open(&m), label_head_close);
    require(bool(ws), "original Q8 head mapping unavailable");
    std::cout << std::setprecision(10) << "head_bind_ms=" << elapsed(start)
        << " vocab=" << v << " hidden=" << m.hidden_dim << " known=" << labels.size() << "\n";
    auto project = [&](const std::vector<float>& h, unsigned first, unsigned count) {
        auto *row = label_head_range(ws.get(), h.data(), first, count);
        require(row != nullptr, "head range replay failed");
        return row;
    };
    for (int p = 0; p < 2; ++p) {
        double final_ms;
        const float *oracle = dense.score(inputs[p], final_ms);
        std::vector<float> expected(oracle,oracle+v);
        const double reference_z = log_partition(expected.data(),v);
        long double independent_sum = 0;
        for (float x : expected) independent_sum += std::exp((long double)x);
        require(std::abs(std::log(independent_sum) - reference_z) < 1e-10L,
                "dense log partition disagrees with the unshifted sum");
        // Save both values at one fence. Overwrite the engine and generic head workspace.
        std::vector<float> retained, other;
        oracle = dense.score(inputs[p],final_ms,&retained,true);
        require(std::memcmp(oracle,expected.data(),v*sizeof(float)) == 0, "dual capture changed logits");
        auto *other_row = dense.score(inputs[1-p],final_ms,&other,true);
        require(log_partition(other_row,v) != reference_z, "stale normalizer control is vacuous");
        project(other,0,v);
        auto *restored = project(retained,0,v);
        require(std::memcmp(restored,expected.data(),v*sizeof(float)) == 0 &&
                log_partition(restored,v) == reference_z, "full head after overwrite");
        std::cout << "global_control prompt=" << p << " exact_f32=" << v
                  << " logZ=" << reference_z << " red_logp=" << expected[2518] - reference_z << "\n";

        for (int count : {0,1,8}) for (int trial = -1; trial < 9; ++trial) {
            for (int slot = 0; slot < 4; ++slot) {
                int narm = (trial + slot + 4) % 4;
                auto arm = static_cast<GlobalArm>(narm);
                std::vector<float> held;
                std::array<double,8> answer{};
                std::array<int,8> ids{};
                Ids remaining = labels;
                double z = 0.0, first_ms = 0.0, later_ms = 0.0;
                start = Clock::now();
                if (arm == GlobalArm::row) {
                    auto *row = dense.score(inputs[p],final_ms);
                    held.assign(row,row+v);
                } else if (arm == GlobalArm::known) {
                    auto *row = dense.score(inputs[p],final_ms);
                    z = log_partition(row,v);
                    for (int id : labels) held.push_back(row[id]);
                } else if (arm == GlobalArm::eager) {
                    auto *row = dense.score(inputs[p],final_ms,&held,true);
                    z = log_partition(row,v);
                } else {
                    dense.score(inputs[p],final_ms,&held);
                }
                double capture_ms = elapsed(start);
                auto read_start = Clock::now();
                for (int k = 0; k < count; ++k) {
                    auto at = k == 0 ? size_t{0} : size_t(-answer[k-1] * 1024) % remaining.size();
                    int id = remaining[at];
                    remaining.erase(remaining.begin()+at);
                    ids[k] = id;
                    double raw;
                    if (arm == GlobalArm::row) {
                        if (k == 0) z = log_partition(held.data(),v);
                        raw = held[id];
                    } else if (arm == GlobalArm::known) {
                        raw = held[index_of(labels,id)];
                    } else if (arm == GlobalArm::lazy && k == 0) {
                        auto *row = project(held,0,v);
                        z = log_partition(row,v);
                        raw = row[id];
                    } else {
                        raw = *project(held,id,1);
                    }
                    answer[k] = raw - z;
                    if (k == 0) {
                        first_ms = elapsed(read_start);
                        read_start = Clock::now();
                    }
                }
                if (count > 1) later_ms = elapsed(read_start);
                double total_ms = elapsed(start);
                if (count || arm == GlobalArm::known || arm == GlobalArm::eager)
                    require(z == reference_z,"original global normalizer mismatch");
                for (int k = 0; k < count; ++k)
                    require(answer[k] == double(expected[ids[k]]) - reference_z,"global logprob mismatch");
                if (trial >= 0) std::cout << "global," << p << "," << count << "," << trial << ","
                    << global_names[narm] << "," << capture_ms << "," << first_ms << ","
                    << later_ms << "," << total_ms << "\n";
            }
        }
    }
}
struct GlobalEdit {
    int changed, query;
    double bias;
};
struct PartitionSummary {
    int leader;
    double all, tail;
};
static double log_add(double a, double b) {
    if (a == -INFINITY) return b;
    if (b == -INFINITY) return a;
    return std::max(a,b) + std::log1p(std::exp(-std::abs(a-b)));
}
static PartitionSummary summarize_partition(const float *row, int n) {
    require(n >= 2, "need a nonempty exclusion tail");
    int leader = int(std::max_element(row,row+n) - row);
    double second = -INFINITY;
    for (int j = 0; j < n; ++j)
        if (j != leader) second = std::max(second,double(row[j]));
    double tail_sum = 0;
    for (int j = 0; j < n; ++j)
        if (j != leader) tail_sum += std::exp(double(row[j])-second);
    double tail = second + std::log(tail_sum);
    double all = log_add(row[leader],tail);
    require(std::isfinite(all) && std::isfinite(tail), "invalid partition or tail");
    return {leader,all,tail};
}
static double edited_score(const PartitionSummary& sums, const GlobalEdit& e,
                           double changed, double query) {
    double rest = e.changed == sums.leader ? sums.tail :
        sums.all + std::log1p(-std::exp(changed - sums.all));
    return (e.query == e.changed ? changed + e.bias : query) - log_add(rest,changed+e.bias);
}
static double dense_edited_partition(const float *row, int n, const GlobalEdit& e) {
    auto logit = [&](int j) { return double(row[j]) + (j == e.changed ? e.bias : 0.0); };
    double mx = -INFINITY, sum = 0;
    for (int j = 0; j < n; ++j) mx = std::max(mx,logit(j));
    for (int j = 0; j < n; ++j) sum += std::exp(logit(j)-mx);
    return mx + std::log(sum);
}
static double dense_edited_score(const float *row, int n, const GlobalEdit& e) {
    return (double(row[e.query]) + (e.query == e.changed ? e.bias : 0.0)) -
        dense_edited_partition(row,n,e);
}
static void verify_edited(double got, double expected) {
    require(expected == -INFINITY ? got == expected :
        std::isfinite(got) && std::abs(got-expected) <= 1e-10, "global edit oracle mismatch");
}
static void edit_controls() {
    for (std::array<float,3> row : {std::array{1000.f,0.f,-1.f}, std::array{7.f,7.f,-9.f}}) {
        auto s = summarize_partition(row.data(),3);
        for (int i = 0; i < 3; ++i) for (int q = 0; q < 3; ++q)
            for (double b : {double(-INFINITY),-4.,4.}) {
                GlobalEdit e{i,q,b};
                verify_edited(edited_score(s,e,row[i],row[q]),dense_edited_score(row.data(),3,e));
            }
        if (row[0] == 1000) require(std::exp(row[0]-s.all) == 1 && std::isfinite(s.tail),
                                    "rounded leader control was vacuous");
    }
}
static void global_edit_panel(const kont_model_t& m, const std::array<Ids,2>& inputs,
                              const Ids& labels, Runner& dense) {
    edit_controls();
    const int v = static_cast<int>(m.vocab_size);
    std::cout << std::setprecision(10);
    for (int p = 0; p < 2; ++p) {
        double final_ms;
        const float *ref = dense.score(inputs[p],final_ms);
        auto summary = summarize_partition(ref,v);
        std::cout << "edit_control prompt=" << p << " leader=" << summary.leader << " leader_mass="
                  << std::exp(ref[summary.leader]-summary.all) << " tail_logZ=" << summary.tail << "\n";
        std::vector<GlobalEdit> edits;
        Values expected;
        for (int k = 0; k < 64; ++k) {
            int id = k % 4 == 0 ? summary.leader : (k % 4 == 1 ? labels[k % labels.size()] : (7919*k)%v);
            int target = k % 5 == 0 ? id : labels[(k+1) % labels.size()];
            if (k == 0) target = labels[0] != id ? labels[0] : labels[1];
            double bias = k % 3 == 0 ? -INFINITY : (k % 3 == 1 ? 4. : -4.);
            edits.push_back({id,target,bias});
            expected.push_back(dense_edited_score(ref,v,edits.back()));
        }
        for (int count : {1,64}) for (int trial = -1; trial < 9; ++trial) {
            for (int slot = 0; slot < 4; ++slot) {
                int arm = (trial+slot+4)%4;
                auto start = Clock::now();
                std::vector<float> held;
                auto *row = arm == 2 ? dense.score(inputs[p],final_ms,&held,true) :
                    dense.score(inputs[p],final_ms);
                PartitionSummary s{};
                if (arm == 1 || arm == 2) s = summarize_partition(row,v);
                if (arm != 2) {
                    held.assign(row,row+v);
                    row = held.data();
                }
                double capture = elapsed(start);
                auto reads = Clock::now();
                Ids ids;
                Values scores;
                if (arm == 2) {
                    for (int j = 0; j < count; ++j) for (int id : {edits[j].changed,edits[j].query})
                        if (std::find(ids.begin(),ids.end(),id)==ids.end()) ids.push_back(id);
                    scores = replay(m,held,ids);
                }
                struct CachedEdit { int id; double bias, z; };
                std::vector<CachedEdit> cache;
                Values result;
                for (int j = 0; j < count; ++j) {
                    auto e = edits[j];
                    if (!arm) result.push_back(dense_edited_score(row,v,e));
                    else if (arm == 3) {
                        if (e.bias == -INFINITY && e.changed == e.query) {
                            result.push_back(-INFINITY);
                            continue;
                        }
                        auto it = std::find_if(cache.begin(),cache.end(),[&](const CachedEdit& c) {
                            return c.id == e.changed && c.bias == e.bias;
                        });
                        if (it == cache.end()) {
                            cache.push_back({e.changed,e.bias,dense_edited_partition(row,v,e)});
                            it = cache.end()-1;
                        }
                        result.push_back(double(row[e.query]) + (e.query == e.changed ? e.bias : 0.) - it->z);
                    } else {
                        double a = arm == 2 ? scores[index_of(ids,e.changed)] : row[e.changed];
                        double b = arm == 2 ? scores[index_of(ids,e.query)] : row[e.query];
                        result.push_back(edited_score(s,e,a,b));
                    }
                }
                double read_ms = elapsed(reads), total = elapsed(start);
                for (int j = 0; j < count; ++j) verify_edited(result[j],expected[j]);
                if (trial >= 0) std::cout << "global_edits," << p << "," << count << "," << trial << ","
                    << std::array{"renormalize","row","residual","grouped"}[arm] << "," << capture
                    << "," << read_ms << "," << total << "\n";
            }
        }
    }
}
static void run(const char *model_path, const char *tokenizer, const char *plan_path, const std::string& mode) {
    bool promotionStudy = mode=="first-layout-switch";
    bool editStudy = mode=="layout-edits";
    bool firstLayout = mode=="first-layout" || promotionStudy || editStudy;
    Plan plan(plan_path, mode=="positions" || firstLayout, mode=="teacher-rows");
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
    if (mode == "teacher-rows") {
        teacher_study(*model,tok.get(),plan,dense);
        return;
    }
    if (mode == "positions" || firstLayout) {
        std::vector<std::vector<float>> rows;
        std::vector<float> residuals;
        Values partitions;
        int captures = firstLayout ? LayoutMaxBatch*LayoutUses : POSITION_COUNT;
        for (int lane = 0; lane < captures; ++lane) {
            int position = plan.positions.owners[lane % POSITION_COUNT];
            auto prefix = inputs[position / 4];
            prefix.push_back(plan.ids[position / 4]);
            prefix.resize(1 + position % 4);
            if (firstLayout) prefix.push_back(1000 + lane / POSITION_COUNT);
            double step;
            auto *oracle = dense.score(prefix,step);
            rows.emplace_back(oracle,oracle+model->vocab_size);
            partitions.push_back(log_partition(oracle,model->vocab_size));
            std::vector<float> retained;
            auto *captured = dense.score(prefix,step,&retained,true);
            require(std::memcmp(captured,rows.back().data(),model->vocab_size*sizeof(float))==0,
                    "capture changed position row");
            residuals.insert(residuals.end(),retained.begin(),retained.end());
            for (int earlier=0; earlier<lane; ++earlier)
                require(partitions[earlier]!=partitions.back(),"indistinguishable position normalizers");
        }
        // Retire the final device slot as well. Worker plans consume only owned values.
        double step;
        dense.score(inputs[0],step);
        if (editStudy) measure_layout_edits(*model,rows,residuals,partitions);
        else if (firstLayout) measure_first_layout(*model,rows,residuals,partitions,promotionStudy);
        else measure_position_panels(*model,rows,residuals,partitions,plan.positions);
        return;
    }
    if (mode == "global-edits") {
        global_edit_panel(*model, inputs, plan.ids, dense);
        return;
    }
    if (mode == "global") {
        global_scores(*model, inputs, plan.ids, dense);
        return;
    }
    if (mode == "adaptive") {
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
    if (argc != 4 && !(argc == 5 && (std::strcmp(argv[4],"adaptive") == 0 ||
                                      std::strcmp(argv[4],"global") == 0 ||
                                      std::strcmp(argv[4],"global-edits") == 0 ||
                                      std::strcmp(argv[4],"positions") == 0 ||
                                      std::strcmp(argv[4],"first-layout") == 0 ||
                                      std::strcmp(argv[4],"first-layout-switch") == 0 ||
                                      std::strcmp(argv[4],"layout-edits") == 0 ||
                                      std::strcmp(argv[4],"teacher-rows") == 0))) return 2;
    try { run(argv[1], argv[2], argv[3], argc == 5 ? argv[4] : "fixed"); }
    catch (const std::exception& e) { std::cerr << e.what() << "\n"; return 1; }
}
