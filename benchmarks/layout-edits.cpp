// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
#include "first-layout.h"
#include <algorithm>
#include <array>
#include <bit>
#include <chrono>
#include <iostream>
#include <memory>
#include <stdexcept>

namespace {
using Clock = std::chrono::steady_clock;
using Row = std::array<int,LayoutMaxIds>;
using Rows = std::vector<std::vector<float>>;
constexpr int width = LayoutMaxIds;
enum Arm { indexFull, packFull, packDiff, packEdit, indexEdit };
constexpr const char *names[] = {"index-full","pack-full","pack-diff","pack-edit","index-edit"};
void check(bool valid,const char *msg) { if (!valid) throw std::runtime_error(msg); }
double elapsed(Clock::time_point start) {
    return std::chrono::duration<double,std::micro>(Clock::now()-start).count();
}

struct Step {
    Row request{};
    std::array<LayoutEdit,width> changes{};
    unsigned rotation=0, count=0;
};
using Episode = std::array<Step,LayoutUses>;

// The authoritative edit stream identifies stable physical slots. Full-list
// consumers receive only the materialized ordered vector from the same event.
Episode workload(int trial,int churn,int vocab) {
    Episode steps{};
    Row physical;
    auto id = [&](int key) { return ((trial+2)*1181 + 421 + key*1999) % vocab; };
    for (int j=0; j<width; ++j) physical[j]=id(j);
    for (int u=0; u<LayoutUses; ++u) {
        auto& s=steps[u];
        s.rotation=(11*u)%width;
        s.count=u ? churn : 0;
        for (unsigned j=0; j<s.count; ++j) {
            unsigned slot=(13*j+7*u)%width;
            int next=id(u*width+j);
            s.changes[j]={slot,physical[slot],next};
            physical[slot]=next;
        }
        for (int j=0; j<width; ++j) s.request[j]=physical[(j+s.rotation)%width];
    }
    return steps;
}

// Fixed capacity exceeds the maximum of 64 old and 64 new distinct IDs.
// Avoid per-transition allocation in the full-list discovery control.
struct SlotIndex {
    std::array<int,256> keys, slots;
    SlotIndex() { keys.fill(-1); }
    unsigned bucket(int key) const {
        unsigned i=(uint32_t(key)*2654435761u)>>24;
        while (keys[i]!=-1 && keys[i]!=key) i=(i+1)%keys.size();
        return i;
    }
    int get(int key) const {
        unsigned i=bucket(key);
        return keys[i]==key ? slots[i] : -1;
    }
    void put(int key,int slot) {
        unsigned i=bucket(key);
        keys[i]=key;
        slots[i]=slot;
    }
};
struct Discovered {
    Row columns;
    std::array<LayoutEdit,width> changes;
    unsigned count=0;
};

Discovered discover(const Row& old,const Row& wanted) {
    Discovered plan{};
    SlotIndex index;
    for (int j=0; j<width; ++j) index.put(old[j],j);
    std::array<bool,width> kept{};
    for (int j=0; j<width; ++j) {
        int slot=index.get(wanted[j]);
        plan.columns[j]=slot;
        if (slot>=0) kept[slot]=true;
    }
    unsigned next=0;
    for (int j=0; j<width; ++j) {
        if (plan.columns[j]>=0) continue;
        int slot=index.get(wanted[j]);
        if (slot<0) {
            while (next<width && kept[next]) ++next;
            check(next<width,"discovery exhausted physical slots");
            slot=next++;
            plan.changes[plan.count++]={unsigned(slot),old[slot],wanted[j]};
            index.put(wanted[j],slot);
        }
        plan.columns[j]=slot;
    }
    return plan;
}

void leaseControl(void *worker,const Rows& rows,const float *states,int vocab,LayoutMode mode) {
    auto workload0=workload(0,1,vocab);
    const Row& seed=workload0[0].request;
    unsigned first;
    size_t bytes=0;
    check(layout_bind(worker,mode,seed.data(),width,&first),"seed rejected");
    check(layout_change(worker,layout_stamp(worker),9,nullptr,0,&bytes) && !bytes,"first view failed");
    LayoutRead old{};
    check(layout_submit_read(worker,states,1,1,&old),"could not submit gated reader");
    auto edit=workload0[1].changes[0];
    check(!layout_change(worker,old.stamp,9,&edit,1,&bytes),"overwrote leased storage");
    check(!layout_bind(worker,mode,seed.data(),width,&first),"rebound leased storage");
    check(layout_change(worker,old.stamp,17,nullptr,0,&bytes) && !bytes,"logical reorder stalled");
    check(!layout_change(worker,old.stamp,0,nullptr,0,&bytes),"stale epoch admitted");
    LayoutRead forged=old;
    forged.rotation=17;
    check(!layout_receive(worker,&forged),"new map substituted for old ticket");
    layout_open_gate(worker);
    auto *out=layout_receive(worker,&old);
    check(out && old.rotation==9,"old view lost");
    for (int j=0; j<width; ++j) {
        auto col=(j+old.rotation)%width;
        check(std::bit_cast<uint32_t>(out[col])==std::bit_cast<uint32_t>(rows[0][seed[(j+9)%width]]),
              "old reader observed replacement");
    }
    auto base=layout_stamp(worker);
    LayoutEdit bad[]={edit,{0,seed[0],vocab}};
    check(!layout_change(worker,base,0,bad,2,&bytes),"invalid tail edit accepted");
    bad[1]=edit;
    check(!layout_change(worker,base,0,bad,2,&bytes),"duplicate slot accepted");
    bad[0].before=-1;
    check(!layout_change(worker,base,0,bad,1,&bytes),"wrong prior row accepted");
    check(!layout_change(worker,{nullptr,base.version},0,&edit,1,&bytes),"wrong owner accepted");
    check(layout_stamp(worker).version==base.version,"failed transaction changed version");
    check(layout_change(worker,base,17,&edit,1,&bytes),"post-retirement edit failed");
    check(bytes==(mode==LayoutIndexed ? 4u : 952u),"incorrect changed byte count");
    LayoutRead fresh{};
    check(layout_submit_read(worker,states,1,0,&fresh) && !layout_receive(worker,&old),"old ticket reused");
    out=layout_receive(worker,&fresh);
    check(out && fresh.rotation==17,"new read failed");
    for (int j=0; j<width; ++j) {
        int expected=j==int(edit.slot) ? edit.after : seed[j];
        check(std::bit_cast<uint32_t>(out[j])==std::bit_cast<uint32_t>(rows[0][expected]),"new payload mismatch");
    }

    Row repeated=seed;
    repeated[1]=edit.after;
    repeated[2]=edit.after;
    auto diff=discover(seed,repeated);
    check(diff.count==1 && diff.columns[1]==diff.columns[2],"duplicate request used two new rows");
}

void run(void *worker,const Rows& rows,const std::vector<float>& states,
         const std::vector<double>& partitions,const Episode& steps,int batch,int churn,int trial,Arm arm) {
    const int values=batch*width;
    std::vector<float> raw(values*LayoutUses);
    std::vector<double> answers(raw.size());
    std::array<double,LayoutUses> bind{}, duration{};
    std::array<size_t,LayoutUses> copied{};
    std::array<int,LayoutUses> startRow{};
    Row physical=steps[0].request, columns{};
    LayoutStamp previous{};
    LayoutMode mode=(arm==indexFull || arm==indexEdit) ? LayoutIndexed : LayoutPacked;
    const size_t stride=mode==LayoutIndexed ? 4 : 952;
    for (int u=0; u<LayoutUses; ++u) startRow[u]=batch*((trial+1+u)%(int(rows.size())/batch));
    auto episodeStart=Clock::now();
    for (int u=0; u<LayoutUses; ++u) {
        const auto& s=steps[u];
        auto start=Clock::now();
        if (!u || arm==indexFull || arm==packFull) {
            unsigned first;
            check(layout_bind(worker,mode,s.request.data(),width,&first),"full bind failed");
            copied[u]=layout_bound_payload(worker);
        } else if (arm==packDiff) {
            auto plan=discover(physical,s.request);
            check(layout_change(worker,previous,0,plan.changes.data(),plan.count,&copied[u]),
                  "discovered edit rejected");
            for (unsigned k=0; k<plan.count; ++k) physical[plan.changes[k].slot]=plan.changes[k].after;
            columns=plan.columns;
        } else {
            check(layout_change(worker,previous,s.rotation,s.changes.data(),s.count,&copied[u]),
                  "slot receipt rejected");
        }
        bind[u]=elapsed(start);
        int at=startRow[u];
        LayoutRead read{};
        check(layout_submit_read(worker,states.data()+size_t(at)*(states.size()/rows.size()),batch,0,&read),
              "submit failed");
        auto *out=layout_receive(worker,&read);
        check(out && read.pitch==width,"receive failed");
        previous=read.stamp;
        for (int b=0; b<batch; ++b) for (int j=0; j<width; ++j) {
            unsigned col=arm==packDiff && u ? columns[j] : (j+read.rotation)%width;
            int dst=u*values+b*width+j;
            raw[dst]=out[b*width+col];
            answers[dst]=double(raw[dst])-partitions[at+b];
        }
        duration[u]=elapsed(start);
    }
    double total=elapsed(episodeStart);
    for (int u=0; u<LayoutUses; ++u) {
        size_t expected=(!u || arm==indexFull || arm==packFull) ? width*stride : churn*stride;
        check(copied[u]==expected,"actual payload writes disagree with declared edit");
        for (int b=0; b<batch; ++b) for (int j=0; j<width; ++j) {
            int dst=u*values+b*width+j, at=startRow[u]+b;
            float want=rows[at][steps[u].request[j]];
            check(std::bit_cast<uint32_t>(raw[dst])==std::bit_cast<uint32_t>(want) &&
                  answers[dst]==double(want)-partitions[at],"ordered answer differs from dense row");
        }
    }
    if (trial<0) return;
    std::cout << "edits," << batch << "," << churn << "," << trial << "," << names[arm] << "," << total;
    for (int u=0; u<LayoutUses; ++u) std::cout << "," << bind[u] << "," << duration[u] << "," << copied[u];
    std::cout << "\n";
}
}

void measure_layout_edits(const kont_model_t& model,const Rows& rows,const std::vector<float>& states,
                          const std::vector<double>& partitions) {
    check(rows.size()==LayoutUses*LayoutMaxBatch && partitions.size()==rows.size() &&
          states.size()==rows.size()*model.hidden_dim,"invalid position fixture");
    size_t capacity=0;
    std::unique_ptr<void,decltype(&layout_worker_close)> worker(layout_worker_open(&model,&capacity),layout_worker_close);
    check(bool(worker),"layout worker unavailable");
    leaseControl(worker.get(),rows,states.data(),model.vocab_size,LayoutIndexed);
    leaseControl(worker.get(),rows,states.data(),model.vocab_size,LayoutPacked);
    std::cout << "lease_controls,passed,capacity," << capacity << "\n";
    for (int batch : {1,8}) for (int churn : {0,1,8,64}) for (int trial=-1; trial<31; ++trial) {
        auto steps=workload(trial,churn,model.vocab_size);
        for (int slot=0; slot<5; ++slot)
            run(worker.get(),rows,states,partitions,steps,batch,churn,trial,Arm((trial+slot+5)%5));
    }
}
