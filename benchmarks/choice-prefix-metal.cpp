// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
// Research worker. Scheme supplies the surviving caller indices after joint tokenization.
#include "kont_abi.h"
#include "kont_backend.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <iomanip>
#include <iostream>
#include <map>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

using Ids = std::vector<int>;
using Seq = std::unique_ptr<kont_seq_t, decltype(&kont_seq_release_all)>;
using Scores = std::map<int, double>;
using Demands = std::map<Ids, Scores>;
static void check(bool ok, const char* why) { if (!ok) throw std::runtime_error(why); }
static bool prefix(const Ids& a, const Ids& b) {
    return a.size() <= b.size() && std::equal(a.begin(), a.end(), b.begin());
}
static Ids encode(kont_tokenizer_t* tok, const std::string& text) {
    Ids ids(text.size()+1);
    int n = kont_tok_encode_into(tok, text.data(), text.size(), ids.data(), ids.size());
    check(n > 0 && n <= 32 && n <= int(ids.size()), "invalid fixture token length");
    ids.resize(n);
    return ids;
}
static Demands demands(const Ids& prompt, const std::vector<Ids>& paths, const Ids& kept) {
    Demands need;
    for (int i : kept) {
        Ids p=prompt;
        for (int id : paths[i]) { need[p][id]=0; p.push_back(id); }
    }
    return need;
}

struct Worker {
    kont_model_t* model;
    kont_arena_t* arena;
    kont_engine_t* engine;
    kont_batch_ctx_t* batch;
    int vocab;
    int rows = 0, submissions = 0;
    explicit Worker(const char* path) :
        model(kont_model_load(path, "gguf", "auto", 16)),
        arena(model ? kont_arena_create(64, kont_model_kv_block_bytes(model)) : nullptr),
        engine(arena ? kont_engine_create("metal",model,arena,64,32) : nullptr),
        batch(engine ? kont_batch_ctx_create(model,64,32) : nullptr),
        vocab(model ? kont_model_vocab_size(model) : 0) {
        check(batch && vocab == 151936 && std::string(kont_engine_backend_name(engine))=="metal",
              "Qwen Metal producer unavailable");
    }
    ~Worker() {
        kont_batch_ctx_destroy(batch); kont_engine_destroy(engine);
        kont_arena_destroy(arena); kont_model_destroy(model);
    }
    Seq sequence(kont_seq_t* parent = nullptr) {
        Seq seq(parent ? kont_seq_fork(parent) : kont_seq_create(arena,2), kont_seq_release_all);
        check(bool(seq),"sequence allocation failed");
        return seq;
    }
    int push(const Seq& seq, const Ids& path, size_t pos, bool logits) {
        int row = kont_batch_push_ex(batch,seq.get(),pos,path.at(pos),nullptr,logits);
        check(row>=0,"batch capacity exceeded");
        return row;
    }
    void submit() {
        int n = kont_batch_size(batch);
        check(n > 0 && kont_engine_batch_exec(engine,batch,1,2)==n,"Metal execution failed");
        rows += n;
        ++submissions;
    }
    void read(int index, Scores& wanted) {
        const float* row = kont_engine_batch_logits_ptr(engine,index);
        check(row,"missing completed logits");
        double mx = *std::max_element(row,row+vocab);
        double sum = 0;
        for (int i=0; i<vocab; ++i) sum += std::exp(double(row[i])-mx);
        double z = mx+std::log(sum);
        for (auto& [id,score] : wanted) {
            check(id>=0 && id<vocab,"invalid target ID");
            score = row[id]-z;
            check(std::isfinite(score) && score<=0,"invalid log probability");
        }
    }

    // Cover every demanded producer by a maximal path. One submit, selective
    // heads and one partition per unique producer even when paths overlap.
    void packed(Demands& need) {
        kont_batch_reset(batch);
        std::vector<Seq> sequences;
        std::map<Ids,int> reads;
        for (auto it=need.begin(); it!=need.end(); ++it) {
            const auto& path = it->first;
            auto next = std::next(it);
            if (next!=need.end() && prefix(path,next->first)) continue;
            auto& seq=sequences.emplace_back(sequence());
            Ids part;
            for (size_t p=0; p<path.size(); ++p) {
                part.push_back(path[p]);
                bool take=need.contains(part) && !reads.contains(part);
                int ix=push(seq,path,p,take);
                if (take) reads.emplace(part,ix);
            }
        }
        submit();
        for (auto& [p,ix] : reads) read(ix,need.at(p));
    }

    // Share KV and forward every distinct producer once. Batch all ready
    // siblings at one depth. The first submit prefills the entire prompt.
    void shared(const Ids& prompt, Demands& need, const std::vector<Ids>& candidates,
                Ids& kept, bool consult) {
        std::map<Ids,Seq> states;
        auto& root=states.emplace(prompt,sequence()).first->second;
        kont_batch_reset(batch);
        for (size_t p=0; p<prompt.size(); ++p) push(root,prompt,p,p+1==prompt.size());
        submit();
        read(prompt.size()-1,need.at(prompt));
        if (consult) {
            std::cout << "(frontier (";
            for (int i : kept) std::cout << std::setprecision(17)
                                         << need.at(prompt).at(candidates[i][0]) << " ";
            std::cout << "))" << std::endl;
            int mask;
            check(bool(std::cin>>mask) && mask>0,"missing survivor response");
            Ids survivors;
            int allowed=0;
            for (int i : kept) {
                allowed |= 1<<i;
                if ((mask>>i)&1) survivors.push_back(i);
            }
            check((mask & ~allowed)==0,"unbound survivor");
            kept=std::move(survivors);
            if (kept.size()==1) return;
            auto reduced=demands(prompt,candidates,kept);
            reduced.at(prompt)=std::move(need.at(prompt));
            need=std::move(reduced);
        }
        for (size_t depth=prompt.size()+1;; ++depth) {
            kont_batch_reset(batch);
            std::map<Ids,int> reads;
            for (auto& [path,values] : need) {
                if (path.size()!=depth) continue;
                auto parent=Ids(path.begin(),path.end()-1);
                auto& seq=states.emplace(path,sequence(states.at(parent).get())).first->second;
                reads.emplace(path,push(seq,path,depth-1,true));
            }
            if (reads.empty()) break;
            submit();
            for (auto& [p,ix] : reads) read(ix,need.at(p));
        }
    }

    // Fresh causal sequence for each candidate. Consume one input token per call.
    double oracle(const Ids& prompt, const Ids& candidate, bool mean) {
        auto seq=sequence();
        Ids all=prompt;
        all.insert(all.end(),candidate.begin(),candidate.end());
        double score=0;
        for (size_t p=0; p+1<all.size(); ++p) {
            bool demanded=p+1>=prompt.size();
            kont_batch_reset(batch);
            push(seq,all,p,demanded);
            submit();
            if (demanded) {
                Scores one{{all[p+1],0}};
                read(0,one);
                score+=one.begin()->second;
            }
        }
        return mean ? score/candidate.size() : score;
    }
};

static int winner(const std::vector<double>& scores, const Ids& kept) {
    return *std::max_element(kept.begin(),kept.end(),[&](int a,int b){return scores[a]<scores[b];});
}

static void serve(Worker& w, kont_tokenizer_t* tok) {
    check(!prefix(encode(tok,"t"),encode(tok,"the")),"boundary merge control did not merge");
    std::cout << "ready" << std::endl;
    int n,shared,mean,audit,external;
    while (std::cin >> n && n) {
        check(n>0 && n<=16 && bool(std::cin>>shared>>mean>>audit>>external),"invalid request");
        std::string text;
        std::getline(std::cin,text);
        std::getline(std::cin,text);
        Ids prompt=encode(tok,text);
        std::vector<Ids> candidates;
        for (int i=0; i<n; ++i) {
            std::string suffix;
            std::getline(std::cin,suffix);
            auto joined=encode(tok,text+suffix);
            check(prefix(prompt,joined) && joined.size()>prompt.size(),"unstable token boundary");
            candidates.emplace_back(joined.begin()+prompt.size(),joined.end());
        }
        if (external || audit) {
            std::cout << "(";
            for (const auto& ids : candidates) {
                std::cout << "(";
                for (int id : ids) std::cout << id << " ";
                std::cout << ")";
            }
            std::cout << ")" << std::endl;
        }
        int mask=(1<<n)-1;
        if (external)
            check(bool(std::cin>>mask) && mask>0 && mask<(1<<n),"invalid candidate set");
        Ids kept,all;
        for (int i=0;i<n;++i) {
            all.push_back(i);
            if ((mask>>i)&1) kept.push_back(i);
        }
        std::vector<double> scores(n);
        w.rows=w.submissions=0;
        if (kept.size()>1) {
            auto need=demands(prompt,candidates,kept);
            if (shared) w.shared(prompt,need,candidates,kept,shared==2); else w.packed(need);
            if (kept.size()>1) for (int i : kept) {
                Ids path=prompt;
                for (int id : candidates[i]) { scores[i]+=need.at(path).at(id); path.push_back(id); }
                if (mean) scores[i]/=candidates[i].size();
            }
        }
        int picked=winner(scores,kept), rows=w.rows, submits=w.submissions;
        if (audit) {
            std::vector<double> gold;
            for (auto& ids : candidates) gold.push_back(w.oracle(prompt,ids,mean));
            check(picked==winner(gold,all),"independent winner mismatch");
            if (kept.size()>1) for (int i : kept)
                check(scores[i]==gold[i],"independent score mismatch");
        }
        std::cout << "(" << picked << " " << rows << " " << submits << ")" << std::endl;
    }
}
int main(int argc, char** argv) {
    try {
        check(argc==3,"expected model and tokenizer paths");
        Worker worker(argv[1]);
        std::unique_ptr<kont_tokenizer_t, decltype(&kont_tok_destroy)> tok(kont_tok_load(argv[2]),kont_tok_destroy);
        check(bool(tok),"tokenizer load failed");
        serve(worker,tok.get());
    } catch(const std::exception& e) { std::cerr << e.what() << std::endl; return 1; }
}
