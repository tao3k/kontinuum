// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
#pragma once
#include "kont_internal.h"

typedef enum { LayoutHost, LayoutIndexed, LayoutPacked, LayoutSpan } LayoutMode;
enum { LayoutMaxIds = 64, LayoutMaxSpan = 128, LayoutMaxBatch = 8, LayoutUses = 8 };
#ifdef __cplusplus
extern "C" {
#endif
// Commands and edits are serialized by the owning fiber. Stamps are local
// to the lifetime of this worker. A reader captures its own output view.
typedef struct { void *owner; uint64_t version; } LayoutStamp;
typedef struct { unsigned slot; int before, after; } LayoutEdit;
typedef struct { LayoutStamp stamp; unsigned rotation, pitch; uint64_t serial; } LayoutRead;
size_t layout_bound_payload(void *worker);
LayoutStamp layout_stamp(void *worker);
int layout_change(void *worker, LayoutStamp base, unsigned rotation, const LayoutEdit *edits,
                  unsigned count, size_t *written);
int layout_submit_read(void *worker, const float *residuals, unsigned batch, int gated, LayoutRead *read);
void layout_open_gate(void *worker);
const float *layout_receive(void *worker, const LayoutRead *read);
void *layout_worker_open(const kont_model_t *m, size_t *capacity);
void layout_worker_close(void *worker);
int layout_bind(void *worker, LayoutMode mode, const int *ids, unsigned count, unsigned *first);
const float *layout_scores(void *worker, const float *residuals, unsigned batch, unsigned *pitch);
#ifdef __cplusplus
}
#include <vector>
void measure_layout_edits(const kont_model_t& model, const std::vector<std::vector<float>>& rows,
                          const std::vector<float>& residuals, const std::vector<double>& partitions);
void measure_first_layout(const kont_model_t& model, const std::vector<std::vector<float>>& rows,
                          const std::vector<float>& residuals, const std::vector<double>& partitions, bool promotionStudy);
#endif
