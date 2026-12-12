// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
#include "first-layout.h"
#include <algorithm>
#include <array>
#include <bit>
#include <chrono>
#include <cmath>
#include <iomanip>
#include <iostream>
#include <memory>
#include <stdexcept>

namespace {
using Clock = std::chrono::steady_clock;
using Rows = std::vector<std::vector<float>>;
enum Shape { contiguous, permuted, strided, scattered };
constexpr const char *shapes[] = {"contiguous","permuted","strided","scattered"};
constexpr const char *modes[] = {"host","indexed","packed","span"};

double micros(Clock::time_point begin) {
    return std::chrono::duration<double,std::micro>(Clock::now()-begin).count();
}

std::vector<int> requested(Shape shape,int trial,int n,int batch,int vocab) {
    std::vector<int> ids(n);
    // The same unseen ordered layout is presented to each arm in one trial.
    int start = (421 + (trial+1)*1163 + batch*397 + n*53) % (vocab-2*n);
    for (int j=0; j<n; ++j) {
        if (shape==permuted) ids[j]=start+(j*5+3)%n;
        else if (shape==strided) ids[j]=start+2*j;
        else if (shape==scattered) ids[j]=(start+1999*j)%vocab;
        else ids[j]=start+j;
    }
    return ids;
}

void checkBinding(void *worker,const Rows& rows,const float *residuals,int vocab) {
    unsigned pitch=0,first=0;
    std::vector<int> ids{vocab-1,0,vocab-1};
    for (LayoutMode mode : {LayoutIndexed,LayoutPacked,LayoutSpan}) {
        if (mode==LayoutSpan) ids={vocab-1,vocab-3,vocab-1};
        for (int change=0; change<2; ++change) {
            if (!layout_bind(worker,mode,ids.data(),ids.size(),&first))
                throw std::runtime_error("boundary binding rejected");
            auto *out=layout_scores(worker,residuals,1,&pitch);
            if (!out) throw std::runtime_error("boundary projection failed");
            for (size_t j=0; j<ids.size(); ++j) {
                unsigned col=mode==LayoutSpan ? unsigned(ids[j])-first : unsigned(j);
                if (std::bit_cast<uint32_t>(out[col])!=std::bit_cast<uint32_t>(rows[0][ids[j]]))
                    throw std::runtime_error("replacement or duplicate ID mismatch");
            }
            std::rotate(ids.begin(),ids.begin()+1,ids.end());
        }
        for (int bad : {-1,vocab}) {
            if (layout_bind(worker,mode,&bad,1,&first) || layout_scores(worker,residuals,1,&pitch))
                throw std::runtime_error("rejected replacement left a usable binding");
        }
    }
    int far[]={0,vocab-1};
    if (layout_bind(worker,LayoutSpan,far,2,&first))
        throw std::runtime_error("oversized span admitted");
}

void episode(void *worker,const Rows& rows,const std::vector<float>& residuals,
             const std::vector<double>& partitions,unsigned h,const std::vector<int>& ids,
             Shape shape,int batch,int trial,LayoutMode mode, bool promotionStudy=false, bool buySixth=false) {
    const int n=int(ids.size()), count=batch*n;
    std::vector<float> raw(LayoutUses*count);
    std::vector<double> delivered(raw.size());
    std::array<double,LayoutUses> cumulative;
    std::array<int,LayoutUses> starts;
    for (int u=0; u<LayoutUses; ++u) starts[u]=batch*((trial+1+u)%(int(rows.size())/batch));
    auto start=Clock::now();
    unsigned first=0;
    if (mode==LayoutHost) {
        for (int id : ids) if (id<0 || size_t(id)>=rows.front().size())
            throw std::runtime_error("invalid host label");
    } else if (!layout_bind(worker,mode,ids.data(),n,&first))
        throw std::runtime_error("qualified layout rejected");
    double bind=micros(start), promotionBind=0;
    for (int u=0; u<LayoutUses; ++u) {
        if (buySixth && u==5) {
            auto change=Clock::now();
            if (!layout_bind(worker,LayoutPacked,ids.data(),n,&first))
                throw std::runtime_error("promotion failed");
            promotionBind=micros(change);
        }
        int at=starts[u];
        unsigned pitch=0;
        const float *scores=nullptr;
        if (mode!=LayoutHost) {
            scores=layout_scores(worker,residuals.data()+size_t(at)*h,batch,&pitch);
            if (!scores) throw std::runtime_error("layout score read failed");
        }
        for (int b=0; b<batch; ++b) for (int j=0; j<n; ++j) {
            int dst=u*count+b*n+j;
            int column=mode==LayoutSpan ? ids[j]-int(first) : j;
            float v=mode==LayoutHost ? rows[at+b][ids[j]] : scores[b*pitch+column];
            raw[dst]=v;
            delivered[dst]=double(v)-partitions[at+b];
        }
        cumulative[u]=micros(start);
    }
    for (int u=0; u<LayoutUses; ++u) for (int b=0; b<batch; ++b) for (int j=0; j<n; ++j) {
        int dst=u*count+b*n+j, owner=starts[u]+b;
        float want=rows[owner][ids[j]];
        if (std::bit_cast<uint32_t>(raw[dst])!=std::bit_cast<uint32_t>(want) ||
            delivered[dst]!=double(want)-partitions[owner])
            throw std::runtime_error(std::string("dense mismatch in ")+modes[mode]);
    }
    if (trial>=0) {
        std::cout << (promotionStudy ? "promotion," : "layout,") << shapes[shape] << "," << batch << "," << n << "," << trial
                  << "," << (buySixth ? "buy6" : modes[mode]) << "," << bind;
        for (double time : cumulative) std::cout << "," << time;
        if (promotionStudy) std::cout << "," << promotionBind;
        std::cout << "\n";
    }
}
}

void measure_first_layout(const kont_model_t& model,const Rows& rows,const std::vector<float>& residuals,
                          const std::vector<double>& partitions,bool promotionStudy) {
    if (rows.size()!=LayoutMaxBatch*LayoutUses || partitions.size()!=rows.size() ||
        residuals.size()!=rows.size()*model.hidden_dim) throw std::runtime_error("invalid layout fixture");
    auto start=Clock::now();
    size_t capacity=0;
    std::unique_ptr<void,decltype(&layout_worker_close)> worker(layout_worker_open(&model,&capacity),layout_worker_close);
    if (!worker) throw std::runtime_error("indexed worker unavailable");
    std::cout << std::setprecision(10) << "worker," << capacity << "," << micros(start) << "\n";
    checkBinding(worker.get(),rows,residuals.data(),model.vocab_size);
    if (promotionStudy) {
        for (int batch : {1,8}) for (int trial=-1; trial<31; ++trial) {
            auto ids=requested(scattered,trial,64,batch,model.vocab_size);
            for (int slot=0; slot<3; ++slot) {
                int arm=(trial+slot+3)%3;
                episode(worker.get(),rows,residuals,partitions,model.hidden_dim,ids,scattered,batch,trial,
                        arm==1 ? LayoutPacked : LayoutIndexed,true,arm==2);
            }
        }
        return;
    }
    for (int batch : {1,8}) for (int n : {8,64})
        for (Shape shape : {contiguous,permuted,strided,scattered}) {
            int arms=shape==scattered ? 3 : 4;
            for (int trial=-1; trial<31; ++trial) {
                auto ids=requested(shape,trial,n,batch,model.vocab_size);
                for (int slot=0; slot<arms; ++slot)
                    episode(worker.get(),rows,residuals,partitions,model.hidden_dim,ids,shape,batch,trial,
                            LayoutMode((trial+slot+arms)%arms));
            }
        }
}
