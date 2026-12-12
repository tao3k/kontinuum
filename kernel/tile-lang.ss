;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tile Language (`:tao3k/kontinuum/kernel/tile-lang`): the single public import path
;;; of the portable GPU tile language, loaded like a standard-library module:
;;;
;;;   (import :tao3k/kontinuum/kernel/tile-lang)
;;;   (import (only-in :tao3k/kontinuum/kernel/tile-lang tile-kernel-2d-tid make-mma-warp-grid))
;;;
;;; Yuanxu module `Kernel.TileLang` (`kernel/tile-lang/`):
;;;   - `lowering.ss`  : backend protocol (`TileLoweringBase.` + Metal, CUDA, ROCm, Ascend, Vulkan)
;;;   - `syntax.ss`    : portable tile-IR syntax (`tile-kernel-*`, `tile-ir-stmts`, `tile-args`)
;;;   - `geometry.ss`  : Lean-4-verified geometry algebra (`tile-layout`, `coop-copy-plan`,
;;;                      `mma-warp-grid`, `register-stream-plan`)
;;;   - `contract.ss`  : tile-engine contract vocabulary (dtype/operator/family symbols,
;;;                      SRAM + live-MMA physics, `tile-kernel-descriptor`, `tile-dispatch-plan`)
;;;   - `objects.ss`, `types.ss`, `interface.ss` : Yuanxu roles (aggregate, contracts, POO declaration)
;;;
;;; All code imports THIS path only; layer and role files are never imported directly.
;;; Depends only on `:clan/poo/object` and `std/contracts`: ZERO kernel, runtime, C/FFI or
;;; vendor-token imports, so `tile-pipeline` (kernels) and `tile-schedule` (dispatch) both
;;; build on it without depending on each other in a cycle.

(import "./tile-lang/objects.ss")

(export (import: "./tile-lang/objects.ss"))
