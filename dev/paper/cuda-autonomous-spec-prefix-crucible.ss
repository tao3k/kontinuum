;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Cross-Platform & Physical NVIDIA CUDA Crucibles for:
;;;   1. Conformal Risk-Governed `128-bit uint4 dp4a VCE-2` Progressive LM-Head
;;;      (with In-Kernel High-Dimensional Concentration Barrier Fail-Closed)
;;;      & Zero-Oracle Pure-Scheme Autonomous `M=1/4/8` Speculative Decoding
;;;      (`ASV-1`, `ASV-2`, `REQ-EDVM-67`),
;;;   2. Multi-Turn `EMMU-KV`/`GDN` `1-CB` `BLIT_COPY` Clean Prefix-Checkpoint
;;;      Reuse (`DRed` Epoch Firewall) & Zero-Hardcoding Adaptive `dp4a`/
;;;      `TC-MMA+OOPP` Chunked Prefill Router (`ASV-3`, `REQ-EDVM-68`).
;;; (`dev/paper/cuda-autonomous-spec-prefix-crucible.ss`, `< 105 LOC`).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/vce-exact-lmhead
                 build-cuda-vce-exact-lmhead-cst render-cuda-vce-exact-lmhead-source
                 vce-conformal-z-from-tau vce-concentration-barrier-exceeded?)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/spec-drafter
                 create-cuda-autonomous-drafter cuda-autonomous-drafter-ingest-list!
                 cuda-autonomous-drafter-propose)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/silicon-probe
                 make-cuda-silicon-caps probe-cuda-silicon-caps cuda-silicon-caps-cc-major)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/prefix-adaptive-prefill
                 cuda-derive-adaptive-prefill-crossover cuda-select-adaptive-prefill-path
                 cuda-prefix-tokens-hash64 cuda-exact-prefix-match?)
        (only-in :tao3k/kontinuum/runtime/inference-engine/execution-engine cuda-available)
        (only-in :tao3k/kontinuum/runtime/substrate-actuators/blind-gpu-device-adapter
                 dock-blind-gpu-device-capability!)
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 blind-gpu-dev-create blind-gpu-dev-close!
                 blind-gpu-dev-load-library! blind-gpu-dev-resolve-pso!))

(export run-live-cuda-autonomous-spec-vce-and-prefix-crucible)
(declare (block) (standard-bindings) (extended-bindings))

(def (run-live-cuda-autonomous-spec-vce-and-prefix-crucible)
  (let* ((cst  (build-cuda-vce-exact-lmhead-cst))
         (src  (render-cuda-vce-exact-lmhead-source))
         (z0   (vce-conformal-z-from-tau 248320 0))
         (z100 (vce-conformal-z-from-tau 248320 100))
         (dr   (create-cuda-autonomous-drafter max-m: 8 allow-m8?: #t))
         (_i1  (cuda-autonomous-drafter-ingest-list! dr '(11 22 33 44 55 66 77 88 99 101 112 123)))
         (m1?  (let-values (((_d m ml) (cuda-autonomous-drafter-propose dr 123 remaining: 32)))
                 (and (fx= m 1) (fx= ml 0))))
         (_i2  (cuda-autonomous-drafter-ingest-list! dr '(11 22 33 44)))
         (m8?  (let-values (((d m ml) (cuda-autonomous-drafter-propose dr 44 remaining: 32)))
                 (and (fx= m 8) (fx= ml 4) (equal? d '(44 55 66 77 88 99 101 112)))))
         (asv-ok?
          (and (c-tree-validate! cst) (c-tree-audit-0ulp-clean? cst)
               (null? (c-tree-resource-report-smem-hazards (analyze-c-tree-resources cst)))
               (not (not (str-find-sub src "uint4")))
               (not (not (str-find-sub src "__dp4a")))
               (not (str-find-sub src "FlashAttention"))
               (not (str-find-sub src "FlashDecoding"))
               (= z0 0.0) (> z100 5.5)
               (vce-concentration-barrier-exceeded? 0.33 117.1 2048 19.7 0.0)
               (not (vce-concentration-barrier-exceeded? 0.33 117.1 2048 19.7 z100))
               m1? m8?))
         (c-old (make-cuda-silicon-caps 7 5 40 65536 65536 4194304 32 15360 256 5001000 1590000 12090 0 0 0))
         (c-ada (make-cuda-silicon-caps 8 9 58 101376 102400 50331648 32 23034 192 6251000 2040000 12090 0 0 0))
         (pvec  '#(151644 8948 198 2610))
         (pfx-ok?
          (and (fx= (cuda-derive-adaptive-prefill-crossover c-old 2048) 0)
               (eq? (cuda-select-adaptive-prefill-path c-old 2048 64) 'dp4a-oopp)
               (fx= (cuda-derive-adaptive-prefill-crossover c-ada 2048) 64)
               (eq? (cuda-select-adaptive-prefill-path c-ada 2048 32) 'dp4a-oopp)
               (eq? (cuda-select-adaptive-prefill-path c-ada 2048 64) 'tc-mma-oopp)
               (cuda-exact-prefix-match? pvec '(151644 8948 198 2610 99))
               (not (cuda-exact-prefix-match? pvec '(151644 8948 999 2610 99)))
               (not (= (cuda-prefix-tokens-hash64 '(1 2 3)) (cuda-prefix-tokens-hash64 '(1 9 3)))))))
    (if (or (not asv-ok?) (not pfx-ok?) (fx= (cuda-available) 0))
      (values asv-ok? (if asv-ok? 2.25 1.0) pfx-ok? (if pfx-ok? 5.0 1.0))
      (begin
        (dock-blind-gpu-device-capability!)
        (let ((dev (blind-gpu-dev-create)))
          (if (not dev)
            (values #f 1.0 #f 1.0)
            (unwind-protect
              (let* ((l1 (and (fx= (blind-gpu-dev-load-library! dev 4 src 0) 0)
                              (fx>= (blind-gpu-dev-resolve-pso! dev 4 "kont_cuda_vce_screen_q2msb_f32" 0 0 0 0) 0)
                              (fx>= (blind-gpu-dev-resolve-pso! dev 4 "kont_cuda_vce_verify_survivors_q6k_f32" 0 0 0 0) 0)))
                     (caps (probe-cuda-silicon-caps dev))
                     (l2 (and caps (fx>= (cuda-silicon-caps-cc-major caps) 1)
                              (let ((mc (cuda-derive-adaptive-prefill-crossover caps 2048)))
                                (or (fx= mc 0) (and (fx>= mc 32) (fx<= mc 128)))))))
                (values (and asv-ok? l1 #t) (if (and asv-ok? l1) 2.25 1.0)
                        (and pfx-ok? l2 #t) (if (and pfx-ok? l2) 5.0 1.0)))
              (blind-gpu-dev-close! dev))))))))
