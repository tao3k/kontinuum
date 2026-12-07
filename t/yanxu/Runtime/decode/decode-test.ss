;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu & Property Tests for the Modular Speculative Decode Engine
;;; (`t/yanxu/Runtime/decode/decode-test.ss`).
;;;
;;; Verifies:
;;;   1. Yuanxu `Runtime.decode` admission & `json-proto` POO strategy inheritance
;;;   2. Runtime JSON extensibility (`json-proto-text` + `.+` over `DecodeBase.`)
;;;   3. First-principles MoE Roofline & Coupon-Collector solver (Lean Theorems 2-4)
;;;   4. Tier-1 Suffix Automaton longest-match-first recall & ring-buffer safety
;;;   5. Adaptive Governor bounds (Lean Theorem 5 / Quint INV-4 & INV-7)
;;;   6. Bit-exact 0-ULP lossless parity & exact KV/state rollback across all lossless profiles

(import :std/test
        (only-in :clan/poo/object .get .@ .+)
        (only-in :clan/poo/type validate)
        :tao3k/kontinuum/init
        :tao3k/kontinuum/models/mtl-graph/json-proto
        :tao3k/kontinuum/runtime/decode/types
        :tao3k/kontinuum/runtime/decode/roofline
        :tao3k/kontinuum/runtime/decode/suffix
        :tao3k/kontinuum/runtime/decode/engine)

(export decode-test)

(def decode-test
  (test-suite "Runtime.decode"

    (test-case "Yuanxu Runtime.decode module admission & 6 built-in json-proto strategies"
      (let* ((mod (.get Runtime decode))
             (names ((.get mod registered-decode-strategies))))
        (for-each
          (lambda (nm)
            (check (and (member nm names) #t) => #t)
            (let ((p ((.get mod resolve-decode-strategy) nm)))
              (check (string=? (.@ p name) nm) => #t)
              (check (<= (.@ p max-batch) 32) => #t)))
          '("b1-baseline" "lossless-spec" "mtp-hybrid" "self-draft" "tree-spec" "turbo-graded-k"))
        ;; Verify inheritance from DecodeBase. (absent JSON fields inherit defaults cleanly!)
        (let ((mtp (resolve-decode-strategy "mtp-hybrid"))
              (trb (resolve-decode-strategy "turbo-graded-k")))
          (check (.@ mtp lossless?) => #t)
          (check (.@ mtp enable-mtp?) => #t)
          (check (.@ mtp persistent-rpc?) => #t)
          (check (.@ trb lossless?) => #f)
          (check (.@ trb graded-topk) => 4))))

    (test-case "Runtime user JSON-proto extension composes cleanly over DecodeBase."
      (let* ((custom-json "{\"name\":\"custom-eagle3\",\"max-gamma\":20,\"enable-tree?\":true,\"tree-branch\":3}")
             (layer (json-proto-text DecodeStrategyContract custom-json source: "inline-test"))
             (proto (.+ DecodeBase. layer)))
        (validate DecodeStrategyContract proto)
        (check (.@ proto name) => "custom-eagle3")
        (check (.@ proto max-gamma) => 20)
        (check (.@ proto enable-tree?) => #t)
        (check (.@ proto tree-branch) => 3)
        ;; Inherited untouched defaults from DecodeBase.
        (check (.@ proto lossless?) => #t)
        (check (.@ proto max-batch) => 32)
        (check (.@ proto enable-suffix?) => #t)))

    (test-case "First-principles MoE Roofline matches Lean Theorems 2-4 on Gemma-4-26B & Qwen4-35B"
      ;; Theorem 2: B=1 impossibility (< 300 tok/s even at 200 GB/s peak!)
      (let ((g1 (estimate-decode-roofline +hw-spec-gemma4-26b+ 1 0.8 0.0 200.0))
            (q1 (estimate-decode-roofline +hw-spec-qwen4-35b+  1 0.8 0.0 200.0)))
        (check (< (roofline-estimate-verify-roofline-tps g1) 100.0) => #t)
        (check (< (roofline-estimate-verify-roofline-tps q1) 160.0) => #t))
      ;; Theorem 3: B=32 coalesced verify exceeds 500 tok/s at 165 GB/s & detects sparse GEMV regime
      (let ((g32 (estimate-decode-roofline +hw-spec-gemma4-26b+ 32 0.92 0.5 165.0))
            (q32 (estimate-decode-roofline +hw-spec-qwen4-35b+  32 0.92 1.5 165.0)))
        (check (> (roofline-estimate-verify-roofline-tps g32) 500.0) => #t)
        (check (> (roofline-estimate-verify-roofline-tps q32) 500.0) => #t)
        (check (roofline-estimate-sparse-gemv-needed? g32) => #t)
        (check (roofline-estimate-sparse-gemv-needed? q32) => #t))
      ;; Optimal gamma selector prefers larger gamma under high acceptance & zero-cost suffix
      (let-values (((g-hi est-hi) (select-optimal-gamma +hw-spec-gemma4-26b+ 0.95 0.0 165.0 31))
                   ((g-lo est-lo) (select-optimal-gamma +hw-spec-gemma4-26b+ 0.20 1.0 165.0 31)))
        (check (> g-hi g-lo) => #t)
        (check (> (roofline-estimate-effective-tps est-hi) 300.0) => #t)))

    (test-case "Tier-1 Suffix Automaton longest-match-first recall and ring safety"
      (let ((sd (make-suffix-drafter 2 8 512)))
        (suffix-drafter-ingest-list! sd '(1 2 3 4 5 6 7 8 9 10 1 2 3))
        ;; Tail is (1 2 3), longest match predicts (4 5 6 7 8)
        (check (suffix-drafter-propose sd 5) => '(4 5 6 7 8))
        ;; Unknown tail yields empty list cleanly (zero false overhead)
        (suffix-drafter-ingest-list! sd '(999 998 997))
        (check (suffix-drafter-propose sd 4) => '())))

    (test-case "Governor clamp-gamma & next-governor-gamma strictly enforce Lean Thm 5 & Quint INV-7"
      ;; Batch never overflows max-seq
      (check (clamp-gamma 31 31 250 256) => 4)
      (check (clamp-gamma 31 31 254 256) => 0)
      ;; Full acceptance widens window (capped at max-gamma); 1-token reject shrinks to 1
      (check (next-governor-gamma 4 5 5 31) => 8)
      (check (next-governor-gamma 20 21 21 31) => 31)
      (check (next-governor-gamma 12 1 13 31) => 1))

    (test-case "Bit-exact 0-ULP lossless parity & exact rollback across all lossless strategies"
      (let ((mod (.get Runtime decode)))
        (for-each
          (lambda (strat-name)
            (let ((tel ((.get mod run-decode-lossless-parity-check) strat-name 40)))
              (check (decode-telemetry-tokens-emitted tel) => 40)
              (check (decode-telemetry-lossless? tel) => #t)
              ;; Speculative strategies must emit 40 tokens in strictly fewer waves than B=1 (40 waves)!
              (unless (string=? strat-name "b1-baseline")
                (check (< (decode-telemetry-waves tel) 40) => #t)
                (check (> (decode-telemetry-avg-accept-len tel) 1.5) => #t))))
          '("b1-baseline" "lossless-spec" "mtp-hybrid" "self-draft" "tree-spec"))))))
