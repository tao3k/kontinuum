;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Proof-Carrying Pre-NVRTC `s-tile-lang +cuda` Hardware-Physics Firewall
;;; Admission Gate (`runtime/inference-engine/features/cuda/nvrtc-certify.ss`).
;;;
;;; Derives live hardware physics strictly from `"KCUD"` silicon probe registers
;;; (`probe-cuda-silicon-caps` -> `stl-cuda.derive-cuda-physics-from-hw-caps`),
;;; certifies EVERY lowered CUDA CST against SM occupancy SMEM cliffs, `Audit0ULP`,
;;; zero SMEM RAW hazards, and the CUDA anti-regression knowledge ledger BEFORE
;;; handing CUDA C++ source to `blind-gpu-dev-load-library!` NVRTC compilation.
;;; Strictly ZERO hardcoded GPU SKUs, ZERO C/FFI, ZERO raw mutexes.

(import (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/compiler/abi/c/tree c-tree->string)
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 blind-gpu-dev-load-library!)
        (prefix-in :tao3k/kontinuum/kernel/s-tile-lang/features/cuda/interface stl-cuda.)
        (prefix-in "./silicon-probe.ss" probe.))

(export cuda-silicon-caps->stile-physics
        cuda-probe-live-stile-physics
        cuda-certify-and-render-nvrtc-bundle!
        cuda-certified-load-library!)

(declare (block) (standard-bindings) (extended-bindings))

;; Convert live `"KCUD"` silicon capabilities into an `s-tile-lang +cuda` POO
;; hardware physics prototype (including probed physical `l2-cache-bytes`).
(def (cuda-silicon-caps->stile-physics caps)
  (if (not (probe.cuda-silicon-caps? caps))
    stl-cuda.CudaHopperPhysics.
    (stl-cuda.derive-cuda-physics-from-hw-caps
      (probe.cuda-silicon-caps-cc-major caps)
      (probe.cuda-silicon-caps-cc-minor caps)
      (probe.cuda-silicon-caps-sm-count caps)
      (probe.cuda-silicon-caps-max-smem-per-block-optin caps)
      (probe.cuda-silicon-caps-max-smem-per-sm caps)
      (probe.cuda-silicon-caps-warp-size caps)
      (probe.cuda-caps-peak-mem-bw-gbps caps)
      l2-cache-bytes: (probe.cuda-silicon-caps-l2-cache-bytes caps))))

(def (cuda-probe-live-stile-physics dev)
  (cuda-silicon-caps->stile-physics (probe.probe-cuda-silicon-caps dev)))

;; Certify every `(list id sram-tier max-barriers cst)` entry against `physics`
;; via `stl-cuda.assert-cuda-cst-admitted-for-nvrtc!` and render concatenated source.
;; Returns `(values cuda-source-string receipts-list)`.
(def (cuda-certify-and-render-nvrtc-bundle! physics (entries : :list))
  (let lp ((xs entries) (srcs '()) (recs '()))
    (if (null? xs)
      (values (apply string-append (reverse srcs)) (reverse recs))
      (let* ((e    (car xs))
             (id   (car e))
             (tier (cadr e))
             (mbar (caddr e))
             (cst  (cadddr e))
             (rec  (stl-cuda.assert-cuda-cst-admitted-for-nvrtc!
                     id cst physics sram-tier: tier max-barriers: mbar)))
        (lp (cdr xs)
            (cons (string-append (c-tree->string cst) "\n") srcs)
            (cons (cons id rec) recs))))))

;; Proof-carrying NVRTC slot loader: certifies ALL CSTs in `entries` against
;; `physics`, then compiles the certified bundle into hardware library `slot`.
;; Fails closed if either the `s-tile-lang +cuda` firewall OR NVRTC rejects!
(def (cuda-certified-load-library! dev (slot : :fixnum) physics (entries : :list)
                                   (tag : :string := "cuda-certified-load-library!"))
  (let-values (((src recs) (cuda-certify-and-render-nvrtc-bundle! physics entries)))
    (let ((rc (blind-gpu-dev-load-library! dev slot src 0)))
      (unless (fx= rc 0)
        (error tag slot rc))
      recs)))
