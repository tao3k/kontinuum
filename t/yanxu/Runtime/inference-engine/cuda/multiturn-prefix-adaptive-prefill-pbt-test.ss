;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for Zero-Hardcoding Adaptive `dp4a`/`TC-MMA+OOPP`
;;; Chunked Prefill Routing & Multi-Turn `EMMU-KV`/`GDN` Clean Prefix-Checkpoint
;;; Reuse with `DRed` Epoch Retraction Firewall (`REQ-EDVM-68`).

(import :std/test
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/silicon-probe
                 make-cuda-silicon-caps probe-cuda-silicon-caps
                 cuda-silicon-caps-cc-major cuda-silicon-caps-sm-count)
        (only-in :tao3k/kontinuum/runtime/substrate-actuators/blind-gpu-device-adapter
                 dock-blind-gpu-device-capability!)
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 blind-gpu-dev-create blind-gpu-dev-close!)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/prefix-adaptive-prefill
                 cuda-derive-adaptive-prefill-crossover
                 cuda-select-adaptive-prefill-path
                 cuda-prefix-tokens-hash64
                 cuda-exact-prefix-match?))

(export cuda-multiturn-prefix-adaptive-prefill-pbt-test)

(def (%mk-caps cc-maj cc-min sms)
  (make-cuda-silicon-caps
    cc-maj cc-min sms 101376 102400 50331648 32 23034 192 6251000 2040000 12090 0 0 0))

(def cuda-multiturn-prefix-adaptive-prefill-pbt-test
  (test-suite "Adaptive dp4a/TC-MMA+OOPP Prefill Router & Multi-Turn EMMU-KV/GDN Prefix Reuse PBT (REQ-EDVM-68)"

    (test-case "Zero-hardcoding adaptive prefill crossover derives dynamically from KCUD register caps & H"
      ;; Legacy `cc_major < 8` -> TC unavailable (`crossover = 0`), always routes to `dp4a-oopp`
      (let ((c-old (%mk-caps 7 5 40)))
        (check (cuda-derive-adaptive-prefill-crossover c-old 2048) => 0)
        (check (cuda-select-adaptive-prefill-path c-old 2048 16) => 'dp4a-oopp)
        (check (cuda-select-adaptive-prefill-path c-old 2048 64) => 'dp4a-oopp)
        (check (cuda-select-adaptive-prefill-path c-old 2048 128) => 'dp4a-oopp))
      ;; `cc_major >= 8` with `58` SMs & `H=2048` -> dynamically derives `M_cross = 64`!
      (let ((c-mid (%mk-caps 8 9 58)))
        (check (cuda-derive-adaptive-prefill-crossover c-mid 2048) => 64)
        (check (cuda-select-adaptive-prefill-path c-mid 2048 21) => 'dp4a-oopp)
        (check (cuda-select-adaptive-prefill-path c-mid 2048 32) => 'dp4a-oopp)
        (check (cuda-select-adaptive-prefill-path c-mid 2048 64) => 'tc-mma-oopp)
        (check (cuda-select-adaptive-prefill-path c-mid 2048 128) => 'tc-mma-oopp))
      ;; Larger `cc_major = 9`, `132` SMs, `H=4096` -> dynamically derives bounded tile crossover!
      (let ((c-big (%mk-caps 9 0 132)))
        (let ((mc (cuda-derive-adaptive-prefill-crossover c-big 4096)))
          (check (and (fx>= mc 32) (fx<= mc 128) (fx= (fxmodulo mc 16) 0)) => #t)
          (check (cuda-select-adaptive-prefill-path c-big 4096 (fx- mc 1)) => 'dp4a-oopp)
          (check (cuda-select-adaptive-prefill-path c-big 4096 mc) => 'tc-mma-oopp)))
      ;; Absent caps -> safe fallback to `dp4a-oopp`
      (check (cuda-derive-adaptive-prefill-crossover #f 2048) => 0)
      (check (cuda-select-adaptive-prefill-path #f 2048 64) => 'dp4a-oopp))

    (test-case "Prefix hash determinism, exact token match guard, and single-token mutation detection"
      (let* ((pfx '(151644 8948 198 2610 525 264 10950 17847 13 151645 198))
             (pvec (list->vector pfx))
             (t1   (append pfx '(151644 872 198 3838 374)))
             (t2   (append pfx '(151644 872 198 9999 888)))
             (mut  '(151644 8948 198 2610 525 999 10950 17847 13 151645 198 151644))
             (shrt '(151644 8948 198)))
        (check (= (cuda-prefix-tokens-hash64 pfx) (cuda-prefix-tokens-hash64 pfx)) => #t)
        (check (not (= (cuda-prefix-tokens-hash64 pfx) (cuda-prefix-tokens-hash64 mut))) => #t)
        (check (cuda-exact-prefix-match? pvec t1) => #t)
        (check (cuda-exact-prefix-match? pvec t2) => #t)
        (check (cuda-exact-prefix-match? pvec pfx) => #t)
        ;; Single-token mutation inside prefix MUST reject (`0` stale reuse!)
        (check (cuda-exact-prefix-match? pvec mut) => #f)
        ;; Shorter prompt MUST reject
        (check (cuda-exact-prefix-match? pvec shrt) => #f)))

    (test-case "Live Linux CUDA physical silicon probe feeds adaptive prefill router cleanly"
      (cond-expand
        (linux
         (dock-blind-gpu-device-capability!)
         (let ((dev (blind-gpu-dev-create)))
           (when dev
             (unwind-protect
               (let* ((caps (probe-cuda-silicon-caps dev))
                      (mc   (cuda-derive-adaptive-prefill-crossover caps 2048)))
                 (check (and caps (fx>= (cuda-silicon-caps-cc-major caps) 1)) => #t)
                 (check (fx>= (cuda-silicon-caps-sm-count caps) 1) => #t)
                 (check (or (fx= mc 0) (and (fx>= mc 32) (fx<= mc 128))) => #t))
               (blind-gpu-dev-close! dev)))))
        (else (check #t => #t))))))
