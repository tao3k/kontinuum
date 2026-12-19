// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
#include "position-panel.h"
#include <algorithm>
#include <array>
#include <bit>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <iomanip>
#include <iostream>
#include <memory>
#include <mutex>
#include <stdexcept>
#include <thread>

namespace {
using Clock = std::chrono::steady_clock;
using Stamp = Clock::time_point;
constexpr int lanes = POSITION_COUNT, labels = POSITION_LABELS;
enum Arm { host, serial, grouped, rectangle, ready, planned };
constexpr const char *names[] = {"host","serial","grouped","rectangle","ready","planned"};
using Plan = std::unique_ptr<void, decltype(&position_plan_close)>;

double us(Stamp start, Stamp end) {
    return std::chrono::duration<double, std::micro>(end-start).count();
}

struct Layout {
    std::array<int,lanes * labels> ids, columns;
    std::vector<int> united;
    explicit Layout(const std::array<int,lanes*labels>& selected, int common) : ids(selected) {
        united.assign(ids.begin(),ids.end());
        std::sort(united.begin(),united.end());
        united.erase(std::unique(united.begin(),united.end()),united.end());
        if (united.size()!=size_t(common+lanes*(labels-common)))
            throw std::runtime_error("unexpected union width");
        for (size_t k = 0; k < ids.size(); ++k)
            columns[k] = std::lower_bound(united.begin(),united.end(),ids[k])-united.begin();
    }
};

Plan prepare(const kont_model_t& model, const Layout& layout, bool rect, int overlap) {
    size_t requested, allocated, packed;
    auto start = Clock::now();
    Plan plan(position_plan_open(&model,rect ? layout.united.data() : layout.ids.data(),
        rect ? layout.united.size() : labels,rect,&requested,&allocated,&packed),position_plan_close);
    if (!plan) throw std::runtime_error("unable to prepare position plan");
    std::cout << "workspace," << overlap << "," << (rect ? "rectangle" : "individual") << ","
        << requested << "," << allocated << "," << packed << "," << us(start,Clock::now()) << "\n";
    return plan;
}

// The producer timestamps admission while holding the same mutex that publishes readiness.
// A simultaneous burst becomes visible atomically. A slow worker cannot move an arrival later.
struct Arrivals {
    std::mutex mutex;
    std::condition_variable wake;
    std::array<Stamp,lanes> enqueue;
    int available = 0;
    void publish(int spacing) {
        auto start = Clock::now();
        for (int i = 0; i < lanes;) {
            if (i) std::this_thread::sleep_until(start + std::chrono::microseconds(i*spacing));
            {
                std::lock_guard guard(mutex);
                auto now = Clock::now();
                do { enqueue[i++] = now; } while (!spacing && i < lanes);
                available = i;
            }
            wake.notify_one();
        }
    }
    int wait(int wanted) {
        std::unique_lock lock(mutex);
        wake.wait(lock,[&]{ return available >= wanted; });
        return available;
    }
};

struct Fixture {
    const std::vector<std::vector<float>>& rows;
    const std::vector<float>& residuals;
    const std::vector<double>& partitions;
    const Layout& layout;
    const std::array<int,lanes+1>& readiness;
    void *individual, *rect;
};

void serve(const Fixture& f, Arm arm, int overlap, int gap, int trial) {
    Arrivals queue;
    std::array<Stamp,lanes> delivered{};
    std::array<double,lanes*labels> answers{};
    std::array<float,lanes*labels> raw{};
    std::vector<float> projected(lanes*f.layout.united.size());
    int commands=0, rectangles=0;
    std::jthread client([&]{ queue.publish(gap); });
    for (int i=0; i<lanes;) {
        const bool full = arm==grouped || arm==rectangle;
        int available = queue.wait(full ? lanes : i+1);
        int end = (full || arm==ready || arm==planned) ? available : i+1;
        bool use_rect = arm==rectangle || (arm==planned && f.readiness[available-i]==2);
        int width = use_rect ? int(f.layout.united.size()) : labels;
        if (arm!=host) {
            if (!position_plan_run(use_rect ? f.rect : f.individual, i, end-i,
                                   f.residuals.data(), projected.data()))
                throw std::runtime_error("position projection failed");
            ++commands;
            rectangles += use_rect;
        }
        for (; i<end; ++i) {
            for (int j=0; j<labels; ++j) {
                int k=i*labels+j;
                raw[k] = arm==host ? f.rows[i][f.layout.ids[k]] :
                    projected[i*width+(use_rect ? f.layout.columns[k] : j)];
                answers[k] = double(raw[k])-f.partitions[i];
            }
            delivered[i] = Clock::now();
        }
    }
    client.join();
    int mismatches=0;
    double error=0;
    for (int i=0; i<lanes; ++i) for (int j=0; j<labels; ++j) {
        int k=i*labels+j;
        float expected=f.rows[i][f.layout.ids[k]];
        if (!std::isfinite(answers[k])) throw std::runtime_error("nonfinite position result");
        mismatches += std::bit_cast<uint32_t>(raw[k])!=std::bit_cast<uint32_t>(expected)
                      || answers[k]!=double(expected)-f.partitions[i];
        error=std::max(error,std::abs(answers[k]-(double(expected)-f.partitions[i])));
    }
    if (mismatches && !rectangles) throw std::runtime_error("independent replay differs from dense oracle");
    if (trial<0) return;
    std::cout << "cohort," << overlap << "," << gap << "," << trial << "," << names[arm] << ","
        << commands << "," << mismatches << "," << error << "," << us(queue.enqueue[0],delivered.back());
    for (int i=0; i<lanes; ++i)
        std::cout << "," << us(queue.enqueue[0],queue.enqueue[i]) << "," << us(queue.enqueue[i],delivered[i]);
    std::cout << "," << rectangles << "\n";
}
}

void measure_position_panels(const kont_model_t& model,const std::vector<std::vector<float>>& rows,
                             const std::vector<float>& residuals,const std::vector<double>& partitions,
                             const PositionLayout& manifest) {
    if (rows.size()!=lanes || residuals.size()!=lanes*model.hidden_dim || partitions.size()!=lanes)
        throw std::runtime_error("unexpected number of retained positions");
    std::cout << std::setprecision(10);
    int descriptor = 0;
    for (int overlap : {8,4,0}) {
        Layout layout(manifest.ids[descriptor++],overlap);
        auto individual=prepare(model,layout,false,overlap);
        auto rect=prepare(model,layout,true,overlap);
        Fixture fixture{rows,residuals,partitions,layout,manifest.readiness,individual.get(),rect.get()};
        for (int gap : {0,250}) for (int trial=-1; trial<31; ++trial)
            for (int slot=0; slot<6; ++slot)
                serve(fixture,Arm((slot+trial+6)%6),overlap,gap,trial);
    }
}
