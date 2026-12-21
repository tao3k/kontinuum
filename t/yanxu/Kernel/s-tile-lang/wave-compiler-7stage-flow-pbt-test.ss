;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for the Unified 7-Stage Proof-Carrying Super-Wave Compiler Flow
;;; (`kernel/s-tile-lang/wave-compiler.ss`), matching Lean 4 Theorems 1–5 in
;;; `dev/proofs/lean/STileLang/SuperwaveCompilerFlowSoundness.lean`.

(import :std/test
        (only-in :clan/poo/object .o .@ .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects)

(export wave-compiler-7stage-flow-pbt-test)

(def wave-compiler-7stage-flow-pbt-test
  (test-suite "s-tile-lang-wave-compiler-7stage-flow-pbt"

    (test-case "7-stage pipeline certifies aligned MLA, GDN, and MoE super-waves across all 5 backends"
      (for-each
        (lambda (op-sym)
          (let* ((cert (.call STileLang. .synthesize-superwave
                              (.o op: op-sym
                                  m-dim: 128 n-dim: 128 k-dim: 256
                                  quant-dtype: 'q4_0
                                  epilogue-vec: 'silu-vrec-nr
                                  npu-profile: 'ascend-910c)))
                 (g    (.@ cert seven-gates))
                 (h    (superwave-certificate->hash cert)))
            (check (.@ cert admitted?) => #t)
            (check (.@ cert reason) => 'certified-all-7-gates)
            (check (.@ cert backends-certified-count) => 5)
            (check (.@ cert backends-total-count) => 5)
            (check (.@ g algebra-0ulp-ok?) => #t)
            (check (.@ g tail-split-uflag-safe?) => #t)
            (check (.@ g sram-lifetime-valid?) => #t)
            (check (.@ g cst-valid-all-backends?) => #t)
            (check (.@ g cst-0ulp-all-backends?) => #t)
            (check (.@ g npu-pipe-deadlock-free?) => #t)
            (check (.@ g npu-hygiene-clean?) => #t)
            (check (> (.@ cert sram-saved-bytes) 0) => #t)
            (check (> (.@ cert sram-compression-ratio) 1.0) => #t)
            (check (string? (.@ cert certificate-fingerprint)) => #t)
            (check (hash-ref h "admitted") => #t)))
        '(mla-absorbed gdn-chunk-wy moe-grouped)))

    (test-case "7-stage pipeline certifies arbitrary non-16 decode (M=1) and prefill (S=1000) across 5 backends"
      (let* ((dec (.call STileLang. .synthesize-superwave
                         (.o op: 'quant-mlp
                             m-dim: 1 n-dim: 128 k-dim: 256
                             quant-dtype: 'q4_0
                             epilogue-vec: 'silu-vrec-nr
                             npu-profile: 'ascend-910c)))
             (pre (.call STileLang. .synthesize-superwave
                         (.o op: 'quant-mlp
                             m-dim: 1000 n-dim: 128 k-dim: 256
                             quant-dtype: 'q4_0
                             epilogue-vec: 'silu-vrec-nr
                             npu-profile: 'ascend-910c))))
        (check (.@ dec admitted?) => #t)
        (check (.@ dec has-non16-tail?) => #t)
        (check (.@ dec uflag-disable-required?) => #t)
        (check (.@ dec backends-certified-count) => 5)
        (check (> (.@ dec sram-saved-bytes) 0) => #t)
        (check (.@ pre admitted?) => #t)
        (check (.@ pre has-non16-tail?) => #t)
        (check (> (.@ pre mac-efficiency-pct) 95.0) => #t)
        (check (.@ pre backends-certified-count) => 5)))

    (test-case "Closed-loop Shadow-Firewall promotion is strictly fail-closed (Lean 4 Theorem 2)"
      (let* ((good-cert (.call STileLang. .synthesize-superwave
                               (.o op: 'mla-absorbed m-dim: 128 n-dim: 128 k-dim: 256
                                   quant-dtype: 'q4_0 npu-profile: 'ascend-910c)))
             (bad-cert  (.o admitted?: #f op-kind: 'mla-absorbed certificate-fingerprint: "bad"))
             (good-abba (.o a1: '(10.0 10.1 9.9 10.0 10.0 10.1)
                            b1: '(3.0 3.1 3.0 2.9 3.0 3.0)
                            b2: '(3.0 3.0 3.1 3.0 2.9 3.0)
                            a2: '(10.1 10.0 10.0 9.9 10.1 10.0)
                            min-speedup: 1.5
                            require-clean-l2-eviction?: #t
                            clean-l2-eviction-mib: 192))
             (slow-abba (.o a1: '(10.0 10.0 10.0 10.0 10.0 10.0)
                            b1: '(11.0 11.0 11.0 11.0 11.0 11.0)
                            b2: '(11.0 11.0 11.0 11.0 11.0 11.0)
                            a2: '(10.0 10.0 10.0 10.0 10.0 10.0)
                            min-speedup: 1.5))
             (block-led (list (hash ("id" "L1") ("status" "active")
                                    ("operator" "mla-absorbed") ("regime" "general"))))
             (p-ok      (.call STileLang. .promote-superwave good-cert good-abba))
             (p-badc    (.call STileLang. .promote-superwave bad-cert good-abba))
             (p-slow    (.call STileLang. .promote-superwave good-cert slow-abba))
             (p-led     (.call STileLang. .promote-superwave good-cert good-abba
                               knowledge-ledger: block-led))
             (ph        (firewall-promotion-receipt->hash p-ok)))
        (check (.@ p-ok admitted?) => #t)
        (check (.@ p-ok reason) => 'promoted-certified-silicon)
        (check (> (.@ p-ok abba-speedup) 3.0) => #t)
        (check (hash-ref ph "admitted") => #t)
        (check (.@ p-badc admitted?) => #f)
        (check (.@ p-badc reason) => 'certificate-not-admitted)
        (check (.@ p-slow admitted?) => #f)
        (check (.@ p-slow reason) => 'abba-gate-rejected)
        (check (.@ p-led admitted?) => #f)
        (check (.@ p-led reason) => 'knowledge-ledger-blocked)))

    (test-case "Multi-SKU matrix compiles ONE algebraic Super-Wave across 4 NPU SKUs cleanly"
      (let* ((mat (.call STileLang. .compare-superwave-skus
                         (.o op: 'mla-absorbed
                             m-dim: 128 n-dim: 128 k-dim: 256
                             quant-dtype: 'q4_0
                             epilogue-vec: 'exp2-poly)))
             (mh  (superwave-sku-matrix->hash mat)))
        (check (.@ mat admitted?) => #t)
        (check (.@ mat sku-count) => 4)
        (check (.@ mat certified-sku-count) => 4)
        (check (symbol? (.@ mat fastest-sku)) => #t)
        (check (> (.@ mat fastest-wave-us) 0.0) => #t)
        (check (hash-ref mh "certified_sku_count") => 4)))))
