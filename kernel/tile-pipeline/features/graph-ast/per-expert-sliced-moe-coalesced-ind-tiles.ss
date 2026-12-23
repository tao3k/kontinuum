;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Composition Facade for 5-Backend Portable Dual-Bucket Cold/Hot
;;; Cross-Token Coalesced Indirect `B = 2..16` MoE Kernels
;;; (`kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-coalesced-ind-tiles.ss`).
;;;
;;; Composes:
;;;   - `moe-coalesced-ind-cold-tiles.ss`: `mg_moe_ind_coalesce_b` + COLD `cnt == 1` (`Q4_K`/`Q4_0`/`Q5_0`/`Q8_0`)
;;;   - `moe-coalesced-ind-hot-amx-tiles.ss`: HOT `cnt >= 2` AMX (`Q4_0` reg direct path) & `sX` kernels
;;;   - `moe-coalesced-ind-hot-pk-tiles.ss`: HOT `cnt >= 2` Paired-K `BK=64` AMX + `cnt in 2..4`
;;;     zero-barrier register-hoisted FP32 0-ULP direct lanes (`Q4_K`/`Q4_0`/`Q5_0`/`Q8_0`)
;;;
;;; Strictly ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/sxhalf-quant-formats
        "./moe-coalesced-ind-cold-tiles.ss"
        "./moe-coalesced-ind-hot-amx-tiles.ss"
        "./moe-coalesced-ind-hot-pk-tiles.ss"
        "./moe-coalesced-ind-hot-w4-v16-tiles.ss")

(export emit-per-expert-sliced-moe-coalesced-ind-tiles-ast)

(def (emit-per-expert-sliced-moe-coalesced-ind-tiles-ast (lowering MetalTileLowering.))
  (list
    (%emit-moe-ind-coalesce-b      lowering)
    (%emit-moe-gu-ind-coal-q4-k    lowering)
    (%emit-moe-gu-ind-coal-q4-0    lowering)
    (%emit-moe-down-ind-coal-32b   lowering 'mg_moe_down_ind_coal_q8_0 'mg_dot4_q8_0 34)
    (%emit-moe-down-ind-coal-32b   lowering 'mg_moe_down_ind_coal_q5_0 'mg_dot4_q5_0 22)
    (%emit-moe-down-ind-coal-32b   lowering 'mg_moe_down_ind_coal_q4_0 'mg_dot4_q4_0 18)
    (%emit-moe-down-ind-coal-256b  lowering 'mg_moe_down_ind_coal_q4_k 'mg_dot4_q4_k 144)
    (%emit-moe-down-ind-coal-256b  lowering 'mg_moe_down_ind_coal_q6_k 'mg_dot4_q6_k 210)
    (%emit-moe-gu-ind-hot-amx      "q4_k" lowering 8 144)
    (%emit-moe-gu-ind-hot-amx      "q4_0" lowering 5 18)
    (%emit-moe-dn-ind-hot-amx      "q8_0" lowering 5 34)
    (%emit-moe-dn-ind-hot-amx      "q5_0" lowering 5 22)
    (%emit-moe-dn-ind-hot-amx      "q4_0" lowering 5 18)
    (%emit-moe-gu-ind-hot-sx       SxQ4K.    lowering)
    (%emit-moe-gu-ind-hot-sx       SxQ4Zero. lowering)
    (%emit-moe-dn-ind-hot-sx       SxQ8Zero. lowering)
    (%emit-moe-dn-ind-hot-sx       SxQ5Zero. lowering)
    (%emit-moe-dn-ind-hot-sx       SxQ4Zero. lowering)
    (%emit-moe-gu-ind-hot-pk-f32    "q4_k" lowering 8 144)
    (%emit-moe-gu-ind-hot-pk-f32    "q4_0" lowering 5 18)
    (%emit-moe-dn-ind-hot-pk-f32    "q8_0" lowering)
    (%emit-moe-dn-ind-hot-pk-f32    "q5_0" lowering)
    (%emit-moe-dn-ind-hot-pk-f32    "q4_0" lowering)
    (%emit-moe-dn-ind-hot-pk-f32    "q4_k" lowering)
    (%emit-moe-dn-ind-hot-pk-f32    "q6_k" lowering)
    (%emit-moe-gu-ind-hot-pk-w4-f32 "q4_k" lowering 8 144)
    (%emit-moe-gu-ind-hot-pk-w4-bk128-f32 lowering)
    (%emit-moe-gu-ind-hot-pk-w8-bk128-bn32-f32 lowering)
    (%emit-moe-gu-ind-hot-pk-w4-f32 "q4_0" lowering 5 18)
    (%emit-moe-dn-ind-hot-pk-w4-f32 "q8_0" lowering)
    (%emit-moe-dn-ind-hot-pk-w4-f32 "q5_0" lowering)
    (%emit-moe-dn-ind-hot-pk-w4-f32 "q4_0" lowering)
    (%emit-moe-dn-ind-hot-pk-w4-f32 "q4_k" lowering)
    (%emit-moe-dn-ind-hot-pk-w4-f32 "q6_k" lowering)
    (%emit-moe-gu-ind-hot-pk-w4-bk128-v16-f32 lowering)
    (%emit-moe-gu-ind-hot-pk-w4-v16-f32 "q4_0" lowering 5 18)
    (%emit-moe-dn-ind-hot-pk-w4-v16-f32 "q8_0" lowering)
    (%emit-moe-dn-ind-hot-pk-w4-v16-f32 "q5_0" lowering)
    (%emit-moe-dn-ind-hot-pk-w4-v16-f32 "q4_0" lowering)
    (%emit-moe-dn-ind-hot-pk-w4-v16-f32 "q4_k" lowering)
    (%emit-moe-dn-ind-hot-pk-w4-v16-f32 "q6_k" lowering)
    (%emit-moe-gu-ind-hot-reg-q4-k  lowering)
    (%emit-moe-dn-ind-hot-reg-q8-0  lowering)))
