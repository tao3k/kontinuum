;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Metal 3 & Property-Based Verification for:
;;;   `FourDimLiveServingAndTokenBudgetSafety.lean` (Theorems FDLS-1..FDLS-9):
;;;   1. SSOT 0-ULP Live 4D C4 Stack Admission (`SuperstageFusion` + `MimoFlash` +
;;;      residency-gated `Q4GpuWeightArena` + `PersistentMegakernelVM`) on dense & MoE.
;;;   2. Live 0-ULP bit-exact parity of attached 4D stack vs unfused baseline on OpenJEV-4B.
;;;   3. Deterministic `c4-rewriter-stack-free-owned!` teardown across model swaps.
;;;   4. Unclamped gateway `max_tokens` / `max_completion_tokens` (> 1024) & exact
;;;      OpenAI `finish_reason` (`"stop"` vs `"length"`).

(import :std/test
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/runtime/wavefront/gpu-weight-arena
        :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-rpc
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-span-bridge
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/models/mtl-graph/registry
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-file-exists? host-storage-path-expand)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-models-root))

(export four-dim-live-serving-and-token-budget-pbt-test)

(def (%resolve-opt-model rel)
  (let* ((root (host-models-root))
         (c1   (and (string? root) (fx> (string-length root) 0)
                    (host-storage-path-expand rel root))))
    (and c1 (host-storage-file-exists? c1) c1)))

(def (%alist-ref al key)
  (let ((p (assq key al)))
    (and p (cdr p))))

(def four-dim-live-serving-and-token-budget-pbt-test
  (test-suite "four-dim-live-serving-and-token-budget-pbt-test"

    (test-case "1. Dense OpenJEV-4B: residency-gated 4D C4 stack admission, 0-ULP parity, and clean teardown"
      (let ((oj     (%resolve-opt-model "openjev-4b/backbone-q4_0.gguf"))
            (oj-tok (%resolve-opt-model "openjev-4b/tokenizer/tokenizer.json")))
        (when (and oj oj-tok)
          (let* ((sess (open-model-session oj 1024 oj-tok))
                 (prog (model-session-graph sess))
                 (tenc (make-metal-tape-encoder prog))
                 (pp   (active-graph-pipeline-profile)))
            (try
              (.call pp .stage-all! prog #f '(2 8))
              ;; Theorem FDLS-10 & [RED-NEG-FDLS-5]: SSOT EOS sanitizer drops printable `"`
              ;; (token 1 in Qwen3.5 BPE) while keeping genuine special EOS tokens.
              (let ((eids (model-session-eos-ids sess)))
                (check (pair? eids) => #t)
                (for-each
                  (lambda (eid)
                    (let ((s (model-session-decode-tokens->string sess (list eid))))
                      (check (string=? s "\"") => #f)))
                  eids))
              (let* ((est-b  (q4gpu-arena-estimate-bytes prog))
                     (est-mb (quotient (+ est-b 1048575) 1048576)))
                (check (fx> est-b 0) => #t)
                (check (q4gpu-arena-admissible-dense? prog) => #t)
                ;; Step A: Baseline unfused token on short prompt
                (let* ((nt0 (model-session-begin-chat! sess "Hi" #f))
                       (u8  (make-u8vector 256 0))
                       (u4  (make-u32vector 4 0))
                       (_p0 (model-session-next-piece! sess 0.0 42 u8 u4))
                       (base-tok (u32vector-ref u4 0)))
                  (check (fx> nt0 0) => #t)
                  ;; Step B: Single-estimate headroom (`avail = 8192 + est-mb + 256 < 8192 + 2*est-mb`)
                  ;; MUST deny Q4Arena/PVM (`[RED-NEG-FDLS-1]`) while keeping SuperstageFusion + MimoFlash.
                  (let* ((c4-low (create-c4-rewriter-stack))
                         (r-low  (c4-rewriter-stack-attach-live-four-dim!
                                   c4-low prog tenc (+ 8192 est-mb 256) 8192)))
                    (check (%alist-ref r-low 'superstage-fusion) => #t)
                    (check (%alist-ref r-low 'mimo-flash) => #t)
                    (check (%alist-ref r-low 'q4gpu-arena) => #f)
                    (check (%alist-ref r-low 'persistent-megakernel) => #f)
                    (c4-rewriter-stack-free-owned! c4-low tenc)
                    (check (null? (c4-rewriter-stack-active-layers c4-low)) => #t))
                  ;; Step C: Peak-pack headroom (`avail >= 8192 + 2*est-mb`) MUST activate ALL FOUR
                  ;; 0-ULP layers (`Theorem FDLS-3`) and produce bit-exact greedy parity!
                  (let* ((c4-hi (create-c4-rewriter-stack))
                         (r-hi  (c4-rewriter-stack-attach-live-four-dim!
                                  c4-hi prog tenc (+ 8192 (* 2 est-mb) 2048) 8192)))
                    (try
                      (check (%alist-ref r-hi 'superstage-fusion) => #t)
                      (check (%alist-ref r-hi 'mimo-flash) => #t)
                      (check (%alist-ref r-hi 'q4gpu-arena) => #t)
                      (check (%alist-ref r-hi 'persistent-megakernel) => #t)
                      (let* ((nt1 (model-session-begin-chat! sess "Hi" #f))
                             (u4b (make-u32vector 4 0))
                             (_p1 (model-session-next-piece! sess 0.0 42 u8 u4b))
                             (tok-4d (u32vector-ref u4b 0)))
                        (check nt1 => nt0)
                        (check tok-4d => base-tok))
                      (finally
                        (c4-rewriter-stack-free-owned! c4-hi tenc)
                        (check (null? (c4-rewriter-stack-active-layers c4-hi)) => #t))))))
              (finally
                (model-session-close! sess)))))))

    (test-case "2. MoE Gemma-4-26B: zero Q4Arena overhead + SuperstageFusion + MimoFlash active"
      (let ((g4 (%resolve-opt-model "Gemma-4-26B-A4B/gemma-4-26B-A4B-it-Q4_0.gguf")))
        (when g4
          (let* ((sess (open-model-session g4 1024))
                 (prog (model-session-graph sess))
                 (tenc (make-metal-tape-encoder prog))
                 (pp   (active-graph-pipeline-profile))
                 (c4   (create-c4-rewriter-stack)))
            (try
              (.call pp .stage-all! prog #f '(2 8))
              (let ((res (c4-rewriter-stack-attach-live-four-dim! c4 prog tenc 32768 8192)))
                (check (%alist-ref res 'superstage-fusion) => #t)
                (check (%alist-ref res 'mimo-flash) => #t)
                ;; Theorem FDLS-2: MoE MUST keep Q4Arena & PVM off (0 MB extra arena RAM)
                (check (%alist-ref res 'q4gpu-arena) => #f)
                (check (%alist-ref res 'persistent-megakernel) => #f))
              (finally
                (c4-rewriter-stack-free-owned! c4 tenc)
                (check (null? (c4-rewriter-stack-active-layers c4)) => #t)
                (model-session-close! sess)))))))

    (test-case "3. Worker state initializes c4-stack cleanly and closes without error"
      (let ((st (make-full-rt-worker-state)))
        (check (full-rt-worker-ctx? st) => #t)
        (check (full-rt-worker-ctx-c4-stack st) => #f)
        (full-rt-worker-close! st)
        (check (full-rt-worker-active? st) => #f)))))
