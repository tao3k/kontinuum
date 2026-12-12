// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
#pragma once
#include "kont_internal.h"

enum { POSITION_COUNT = 8, POSITION_LABELS = 8 };

#ifdef __cplusplus
extern "C" {
#endif
// One prepared serial worker with either one rectangle or eight individual lanes.
void *position_plan_open(const kont_model_t *model, const int *ids, unsigned columns,
                         int rectangle, size_t *requested, size_t *allocated, size_t *packed);
void position_plan_close(void *handle);
int position_plan_run(void *handle, unsigned first, unsigned count,
                      const float *residuals, float *output);
#ifdef __cplusplus
}
#include <array>
#include <vector>
struct PositionLayout {
    std::array<int,POSITION_COUNT> owners;
    std::array<int,POSITION_COUNT+1> readiness;
    std::array<std::array<int,POSITION_COUNT*POSITION_LABELS>,3> ids;
};
void measure_position_panels(const kont_model_t& model,
                            const std::vector<std::vector<float>>& rows,
                            const std::vector<float>& residuals,
                            const std::vector<double>& partitions,
                            const PositionLayout& manifest);
#endif
