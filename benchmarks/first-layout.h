// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
#pragma once
#include "kont_internal.h"

typedef enum { LayoutHost, LayoutIndexed, LayoutPacked, LayoutSpan } LayoutMode;
enum { LayoutMaxIds = 64, LayoutMaxSpan = 128, LayoutMaxBatch = 8, LayoutUses = 8 };
#ifdef __cplusplus
extern "C" {
#endif
void *layout_worker_open(const kont_model_t *m, size_t *capacity);
void layout_worker_close(void *worker);
int layout_bind(void *worker, LayoutMode mode, const int *ids, unsigned count, unsigned *first);
const float *layout_scores(void *worker, const float *residuals, unsigned batch, unsigned *pitch);
#ifdef __cplusplus
}
#include <vector>
void measure_first_layout(const kont_model_t& model, const std::vector<std::vector<float>>& rows,
                          const std::vector<float>& residuals, const std::vector<double>& partitions, bool promotionStudy);
#endif
