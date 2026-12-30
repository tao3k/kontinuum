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
        (only-in :tao3k/kontinuum/compiler/abi/c-ast sexpr->c-tree)
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 blind-gpu-dev-load-library!)
        (prefix-in :tao3k/kontinuum/kernel/s-tile-lang/interface stl.)
        (prefix-in :tao3k/kontinuum/kernel/s-tile-lang/features/cuda/interface stl-cuda.)
        (prefix-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/holographic-moe-corouter-ast holo-ast.)
        (prefix-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/logit-entropy-sensor-ast ent-ast.)
        (prefix-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/super-block-certified-attn-batch-ast s32b-ast.)
        (prefix-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/super-block-certified-attn-ast s32-ast.)
        (prefix-in "./silicon-probe.ss" probe.))

(export cuda-silicon-caps->stile-physics
        cuda-probe-live-stile-physics
        cuda-certify-and-render-nvrtc-bundle!
        cuda-certified-load-library!
        cuda-load-certified-stile-slot7!)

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

;; Certify and load ONE unified Slot-7 NVRTC bundle containing optional FP16 TC
;; prefill (`tensorcore-oopp`), portable `s-tile-lang` INT8 `m16n8k32` `Q8_0 x Q8_1`,
;; `EMMU` FP16-Store/FP32-Acc GDN, and existing 5-backend `kont_holo_moe_coroute_b`,
;; `kont_logit_entropy_b`, and `OOPP` Super32 attention kernels.
(def (cuda-load-certified-stile-slot7! dev phys (tc? : :boolean) (tc-oopp-cst : :t := #f))
  (let* ((L        stl-cuda.CudaTileLowering.)
         (cst-tc   (sexpr->c-tree (stl.emit-portable-q80-tc-int8-unit L) #t))
         (cst-moe  (sexpr->c-tree (stl.emit-portable-moe-tc-int8-unit L) #t))
         (cst-lm   (sexpr->c-tree (stl.emit-portable-lmhead-q6k-tc-unit L) #t))
         (cst-fast (sexpr->c-tree (stl.emit-portable-tc-fast-m8-and-q4k-unit L) #t))
         (cst-gdn  (sexpr->c-tree (stl.emit-portable-emmu-fp16-gdn-unit L) #t))
         (cst-gsp  (sexpr->c-tree (stl.emit-portable-emmu-fp16-gdn-spec-unit L) #t))
         (cst-het  (sexpr->c-tree (stl.emit-portable-emmu-q8-and-hetero-gdn-unit L) #t))
         (cst-cr   (sexpr->c-tree (stl.emit-portable-corouter-fast-unit L) #t))
         (cst-op   (sexpr->c-tree (stl.emit-portable-oopp-paged-f16-unit L) #t))
         (cst-holo (sexpr->c-tree
                     (cons 'cuda-unit
                           (append (stl-cuda.emit-cuda-portable-compat-prelude)
                                   (list (s32b-ast.emit-gqa-certified-plan-struct))
                                   (holo-ast.emit-holographic-moe-corouter-kernels L)))
                     #t))
         (cst-ent  (sexpr->c-tree (cons 'cuda-unit (ent-ast.emit-logit-entropy-sensor-kernels L)) #t))
         (s32-all  (s32-ast.emit-gqa-certified-super32-f16-items L include-mimo?: #f include-d512?: #f))
         (s32-sub  (filter (lambda (it)
                             (or (and (pair? it) (eq? (car it) 'inline-fn)
                                      (memq (caddr it) '(cs32_sig cs32_is_org cs32_is_excluded)))
                                 (and (pair? it) (eq? (car it) 'kernel)
                                      (memq (cadr it) '(kont_gqa_certified_env_range_f16
                                                        kont_gqa_certified_super32_f16_d256
                                                        kont_gqa_certified_super32_batch_f16_d256)))))
                           s32-all))
         (cst-s32  (sexpr->c-tree (cons 'cuda-unit s32-sub) #t))
         (entries  (append
                     (if (and tc? tc-oopp-cst)
                       (list (list 'tensorcore-oopp 'tc-mma 8 tc-oopp-cst))
                       '())
                     (if tc?
                       (list (list 'stile-tc-int8     'high-occ-cta 10 cst-tc)
                             (list 'stile-moe-tc-int8 'high-occ-cta 14 cst-moe)
                             (list 'stile-lm-q6k-tc   'high-occ-cta 10 cst-lm)
                             (list 'stile-tc-fast-m8  'high-occ-cta 14 cst-fast))
                       '())
                     (list (list 'stile-emmu-gdn      'high-occ-cta 4  cst-gdn)
                           (list 'stile-emmu-gdn-spec 'high-occ-cta 4  cst-gsp)
                           (list 'stile-emmu-q8-het   'high-occ-cta 8  cst-het)
                           (list 'stile-corouter-fast 'high-occ-cta 12 cst-cr)
                           (list 'stile-oopp-paged-16 'high-occ-cta 12 cst-op)
                           (list 'stile-holo-moe      'high-occ-cta 10 cst-holo)
                           (list 'stile-logit-ent     'high-occ-cta 8  cst-ent)
                           (list 'stile-oopp-s32      'high-occ-cta 20 cst-s32)))))
    (cuda-certified-load-library! dev 7 phys entries "cuda-spec-attach: certified s-tile-lang slot 7")))
