;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Comprehensive Unit, Differential Soundness PBT & Real-Metal Actuator Tests for:
;;;   1. POO UMA-Headroom-Adaptive MoE Residency & JSON-Proto Spec Binding
;;;   2. `L -> L+1` Co-Router Hot-Reload Actuator & 3-Way Live Certificate Parity
;;;   3. `GraphPipelineKmslFastProxy.` Zero-Codegen `.kmsl` Fast Path
;;;   4. Trigger A/B Zero-Load Pre-Filter Differential Soundness vs Real `thought-graph`
;;;   5. Real Metal 3 Zero-CB Completed Ticket (`n_dispatches == 0`, R5) &
;;;      `bit 59` `gpuAddress` Table Write + `0ULL` Clear (`R6`)
;;; (`t/yanxu/Runtime/expert-slab-hot-reload-and-triple-cert-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@ .+ .o .call)
        :tao3k/kontinuum/std/algorithms/certificate-morph-and-swap-guard-policy
        :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        (only-in :tao3k/kontinuum/profiles/inference/headroom-overclock
                 ExpertSlabHotReloadDefaultSpec.
                 validate-expert-slab-hot-reload-spec!)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
                 active-graph-pipeline-profile)
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/expert-slab-hot-reload
        :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
        :tao3k/kontinuum/runtime/wavefront/entropy-certificate-bridge
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-cone-frontends
                 StreamingNaturalForkCompiler.
                 extract-prompt-enumerated-items
                 stream-fork-observe-text))

(export expert-slab-hot-reload-and-triple-cert-test)

(def expert-slab-hot-reload-and-triple-cert-test
  (test-suite "expert-slab-hot-reload-and-triple-cert"

    (test-case "1. Dual accelerator parity and caller-floor SSOT"
      (check (certificate-morph-sync-pair? 0 0 0 #t #t) => #t)
      (check (certificate-morph-sync-pair? 0 0 2 #t #t) => #f)
      (check (certificate-morph-sync-pair? 0 0 2 #t #f) => #t))

    (test-case "2. EntropyCertificateBridge propagates BoundedKl & high-surprisal tighten to pdrv"
      (let* ((pdrv (pre-wired-expert-slab-driver-create #f #f ""))
             (cb   (create-entropy-certificate-bridge
                     caller-floor: BoundedKlCert.
                     pdrv-opt:     pdrv)))
        (entropy-certificate-bridge-reset! cb)
        ;; Under BoundedKlCert. caller floor, pdrv starts immediately at bounded-kl (no 6-wave cold lockout)
        (check (pre-wired-expert-slab-driver-cert-kind pdrv) => 'bounded-kl)
        (check (< (pre-wired-expert-slab-driver-res-mass-floor-q16 pdrv) 65536) => #t)
        ;; Calm waves keep pdrv at bounded-kl and relax bridge eff-rank cleanly
        (entropy-certificate-bridge-observe-wave! cb #t 400 900)
        (entropy-certificate-bridge-observe-wave! cb #t 400 900)
        (entropy-certificate-bridge-observe-wave! cb #t 400 900)
        (check (pre-wired-expert-slab-driver-cert-kind pdrv) => 'bounded-kl)
        ;; High-surprisal spike (> 3500 mbits) tightens pdrv to argmax-invariant for that step
        (entropy-certificate-bridge-observe-wave! cb #t 3800 900)
        (check (pre-wired-expert-slab-driver-cert-kind pdrv) => 'argmax-invariant)
        ;; Next calm wave relaxes pdrv back to bounded-kl immediately
        (entropy-certificate-bridge-observe-wave! cb #t 400 900)
        (check (pre-wired-expert-slab-driver-cert-kind pdrv) => 'bounded-kl))
      ;; Under ZeroUlpExactCert. caller floor, pdrv stays strictly at zero-ulp-exact (65536)
      (let* ((pdrv2 (pre-wired-expert-slab-driver-create #f #f ""))
             (cb2   (create-entropy-certificate-bridge
                      caller-floor: ZeroUlpExactCert.
                      pdrv-opt:     pdrv2)))
        (entropy-certificate-bridge-reset! cb2)
        (check (pre-wired-expert-slab-driver-cert-kind pdrv2) => 'zero-ulp-exact)
        (check (pre-wired-expert-slab-driver-res-mass-floor-q16 pdrv2) => 65536)
        (entropy-certificate-bridge-observe-wave! cb2 #t 200 1000)
        (check (pre-wired-expert-slab-driver-cert-kind pdrv2) => 'zero-ulp-exact)))

    (test-case "3. L->L+1 Co-Router hot-reload learns transitions, tracks hits, and respects anti-thrash gate"
      (let* ((pool (create-pre-wired-pool-state 4 16 2 slice-bytes: 1048576 dense-and-kv-mib: 100 um2a-wired-budget-mib: 400 cap-per-layer: 4))
             (st   (create-expert-slab-hot-reload-state 4))
             (lays (vector (vector "" 0 1024 "" 0 1024)
                           (vector "" 0 1024 "" 0 1024)
                           (vector "" 0 1024 "" 0 1024)
                           (vector "" 0 1024 "" 0 1024)))
             (g0 (lambda (v) (vector-ref v 0)))
             (g1 (lambda (v) (vector-ref v 1)))
             (g2 (lambda (v) (vector-ref v 2))))
        (pre-wired-pool-activate-pools! pool)
        ;; Wave 1: learn (L0 top1=3) -> (L1 experts=(7 9))
        (set! (expert-slab-hot-reload-state-prev-top1 st) -1)
        (expert-slab-hot-reload-step! st #f pool lays 0 '(3 4) g0 g1 g2 g0 g1 g2)
        (expert-slab-hot-reload-step! st #f pool lays 1 '(7 9) g0 g1 g2 g0 g1 g2)
        (check (expert-slab-hot-reload-state-corouter-obs st) => 1)
        ;; Wave 2: L0 activates 3 -> predicts cold experts (7 9) at L1 & advises them!
        (set! (expert-slab-hot-reload-state-prev-top1 st) -1)
        (expert-slab-hot-reload-step! st #f pool lays 0 '(3 4) g0 g1 g2 g0 g1 g2)
        (check (>= (expert-slab-hot-reload-state-advise-experts st) 2) => #t)
        ;; L1 actually activates (7 9) -> records 2 real hot-reload prediction hits!
        (expert-slab-hot-reload-step! st #f pool lays 1 '(7 9) g0 g1 g2 g0 g1 g2)
        (check (expert-slab-hot-reload-state-advise-hits st) => 2)
        ;; Anti-thrash gate: when prefetch-ok? = #f, predicted experts are skipped, not advised!
        (let ((before-adv (expert-slab-hot-reload-state-advise-experts st)))
          (set! (expert-slab-hot-reload-state-prefetch-ok? st) #f)
          (set! (expert-slab-hot-reload-state-prev-top1 st) -1)
          (expert-slab-hot-reload-step! st #f pool lays 0 '(3 4) g0 g1 g2 g0 g1 g2)
          (check (expert-slab-hot-reload-state-advise-experts st) => before-adv)
          (check (> (expert-slab-hot-reload-state-advise-skips st) 0) => #t))))

    (test-case "4. ExpertSlabHotReloadPolicy inherits validated L1 json-proto spec and live UMA wave refresh"
      (check (.@ ExpertSlabHotReloadPolicy. policy-id) => 'expert-slab-uma-adaptive-hot-reload)
      (check (.@ ExpertSlabHotReloadPolicy. pool-safety-margin-mib) => 4096)
      (check (.@ ExpertSlabHotReloadPolicy. mono-safety-margin-mib) => 1536)
      (check (.@ ExpertSlabHotReloadPolicy. single-cb-min-cap-pct) => 25)
      (check-exception
        (validate-expert-slab-hot-reload-spec!
          (.+ ExpertSlabHotReloadPolicy. (.o pool-safety-margin-mib: 2560)))
        true)
      (let ((st (create-expert-slab-hot-reload-state 4)))
        (expert-slab-hot-reload-begin-wave! st)
        (check (expert-slab-hot-reload-state-wave-counter st) => 1)
        (check (boolean? (expert-slab-hot-reload-state-prefetch-ok? st)) => #t)
        (let ((stats (expert-slab-hot-reload-stats st)))
          (check (pair? (assq 'hr-prefetch-ok? stats)) => #t))))

    (test-case "5. Active GraphPipelineProfile provides pipeline key and emits non-empty base MSL"
      (let ((pp (active-graph-pipeline-profile)))
        (check (list? (.call pp .pipeline-key)) => #t)
        (let ((s (.call pp .emit-base-msl)))
          (check (and (string? s) (> (string-length s) 1000)) => #t))))

    (test-case "6. Differential soundness PBT: zero-load Trigger A/B pre-filters NEVER miss real enumerations or headings"
      (let* ((obs (.@ StreamingNaturalForkCompiler. stream-observer))
             (max-h (.@ obs max-headings))
             (min-h (.@ obs min-headings))
             (prompts
               '(""
                 "asd"
                 "hello"
                 "给我念一首诗1000字左右"
                 "Explain how Metal 3 indirect buffers work in one short paragraph."
                 "Compare:\n1. Apple Metal\n2. CUDA\n3. Vulkan"
                 "1. First topic\n2. Second topic\n3. Third topic"
                 "1) Alpha\n2) Beta\n3) Gamma"
                 "Please cover:\n- Latency\n- Energy\n- Correctness"
                 "* One\n* Two\n* Three"
                 "## Section A\n## Section B"
                 "### Part 1\n### Part 2\n### Part 3"
                 "Inline list: 1. Foo 2. Bar"
                 "What is 2+2? And why does 3*4 = 12?"
                 "Line one without list markers\nLine two plain text\nLine three plain text"
                 "中文提示：请分点说明\n1. 架构\n2. 形式化\n3. 实测"))
             (streams
               '("Hello! How can I help you today?"
                 "It looks like you typed random characters.\nHow can I help?"
                 "## Overview\nFirst paragraph.\n## Architecture\nSecond paragraph.\n"
                 "Here is the plan:\n1. First step\nDetails.\n2. Second step\nMore details.\n"
                 "Summary:\n- Item A\nDetails A\n- Item B\nDetails B\n"
                 "### A\nbody\n### B\nbody\n### C\nbody\n"
                 "Just three lines\nof normal prose\nwithout any headings.\n")))
        ;; Trigger A soundness: whenever real extractor finds >= min-headings, pre-filter MUST be #t!
        (for-each
          (lambda (p)
            (let ((items (extract-prompt-enumerated-items p max-h))
                  (pre?  (natural-fork-prompt-might-enumerate? p)))
              (when (>= (length items) min-h)
                (check pre? => #t))))
          prompts)
        ;; Trigger A fast-skip verification: single-line plain prose MUST return #f (0 cold dlopen!)
        (for-each
          (lambda (plain)
            (check (natural-fork-prompt-might-enumerate? plain) => #f))
          '("asd" "hello" "给我念一首诗1000字左右"
            "Explain how Metal 3 indirect buffers work in one short paragraph."))
        ;; Trigger B soundness: whenever real stream observer signals ready?, pre-filter MUST be #t!
        (for-each
          (lambda (s)
            (let ((res  (stream-fork-observe-text obs s))
                  (pre? (natural-fork-stream-might-have-headings? s)))
              (when (.@ res ready?)
                (check pre? => #t))))
          streams)))

    (test-case "7. Real Metal 3 zero-CB completed ticket (R5) and bit 59 gpuAddress write + 0ULL clear (R6)"
      (let ((prog (gpu-prog-create #f 64)))
        (dynamic-wind
          void
          (lambda ()
            ;; R5: Submitting n_dispatches == 0 MUST return a valid pre-completed ticket (>= 0)
            ;; whose wait returns 0 without double-reap failure!
            (let* ((tape (make-u8vector 256 0))
                   (tk0  (gpu-prog-submit-tape! prog tape 0 0)))
              (check (>= tk0 0) => #t)
              (check (gpu-prog-wait-ticket! prog tk0) => 0)
              (gpu-prog-release-tickets! prog))
            ;; R6: bit 59 writes non-zero 64-bit MTLBuffer.gpuAddress into UMA table slot,
            ;; and writing `+dev-buf-dummy+` clears that exact slot back to `0ULL` before unbind!
            (let* ((tbl-buf (gpu-prog-alloc-raw-buf! prog 32 0))
                   (src-buf (gpu-prog-alloc-raw-buf! prog 256 0))
                   (rd      (make-u32vector 8 0)))
              (check (>= tbl-buf 0) => #t)
              (check (>= src-buf 0) => #t)
              ;; Write src-buf's gpuAddress into slot 2 of tbl-buf (bytes 16..23)
              (check (gpu-prog-write-handle-gpu-addr! prog tbl-buf 2 src-buf) => 0)
              (check (gpu-prog-read-u32! prog tbl-buf 0 rd 8) => 0)
              (check (or (> (u32vector-ref rd 4) 0) (> (u32vector-ref rd 5) 0)) => #t)
              ;; Clear slot 2 back to 0ULL via +dev-buf-dummy+ BEFORE unbind/free!
              (check (gpu-prog-write-handle-gpu-addr! prog tbl-buf 2 +dev-buf-dummy+) => 0)
              (check (gpu-prog-read-u32! prog tbl-buf 0 rd 8) => 0)
              (check (u32vector-ref rd 4) => 0)
              (check (u32vector-ref rd 5) => 0)
              (gpu-prog-free-buf! prog src-buf)
              (gpu-prog-free-buf! prog tbl-buf)))
          (lambda ()
            (gpu-prog-close! prog)))))))
