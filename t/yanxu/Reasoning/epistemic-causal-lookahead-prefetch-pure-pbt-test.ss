;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Branch-Complete Pure PBT Suite for Constitutional Law 23:
;;;   `reasoning/temporal-causality/epistemic-causal-lookahead-prefetch-policy.ss`

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-prefix-floor-tiered-disk-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-lookahead-prefetch-policy)

(export epistemic-causal-lookahead-prefetch-pure-pbt-test)

(def (%mk-pf-fence gen: (gen 5) model: (model "m-1") arch: (arch 7) dtype: (dtype "fp16") tenant: (tenant "t-1")
                   epoch: (epoch 3) entity: (entity "e-next") tsha: (tsha "sha-1")
                   sha-ok?: (sha-ok? #t) hdr-ok?: (hdr-ok? #t) recur: (recur 48) hbytes: (hbytes 32768) gpu: (gpu 0))
  (make-causal-prefetch-fence-record
    gen model arch dtype tenant epoch entity tsha sha-ok? hdr-ok? recur hbytes gpu))

(def (%mk-pf-query model: (model "m-1") arch: (arch 7) dtype: (dtype "fp16") tenant: (tenant "t-1")
                   epoch: (epoch 3) entity: (entity "e-next") tsha: (tsha "sha-1")
                   gdn?: (gdn? #t) exp-recur: (exp-recur 48))
  (make-tier-disk-live-query
    model arch dtype tenant epoch entity tsha gdn? exp-recur))

(def epistemic-causal-lookahead-prefetch-pure-pbt-test
  (test-suite "epistemic-causal-lookahead-prefetch-pure-pbt-test"
    (test-case "streaming-kslab-header-admit pre-rejects all corrupt cases with 0 alloc bytes"
      ;; Valid header with large payload (clamped to chunk cap) and small payload (< 4096)
      (let* ((d-big (streaming-kslab-admit-header
                      StreamingKontslbCodecPolicy.
                      (make-stream-kslab-header-probe #t #t 1 (+ 64 8388608) 8388608 16777216)))
             (d-cap-over (streaming-kslab-header-admit
                           (make-stream-kslab-header-probe #t #t 1 (+ 64 8388608) 8388608 16777216)
                           chunk-cap: 8388608))
             (d-cap-mid (streaming-kslab-header-admit
                          (make-stream-kslab-header-probe #t #t 1 (+ 64 65536) 65536 131072)
                          chunk-cap: 16384))
             (d-sml (streaming-kslab-header-admit
                      (make-stream-kslab-header-probe #t #t 1 (+ 64 512) 512 4096)
                      chunk-cap: 1024))
             (d-zero (streaming-kslab-header-admit
                       (make-stream-kslab-header-probe #t #t 1 64 0 4096)))
             (d-nonreg (streaming-kslab-header-admit
                         (make-stream-kslab-header-probe #f #t 1 128 64 4096)))
             (d-magic  (streaming-kslab-header-admit
                         (make-stream-kslab-header-probe #t #f 1 128 64 4096)))
             (d-ver    (streaming-kslab-header-admit
                         (make-stream-kslab-header-probe #t #t 2 128 64 4096)))
             (d-trunc  (streaming-kslab-header-admit
                         (make-stream-kslab-header-probe #t #t 1 32 0 4096)))
             (d-neg    (streaming-kslab-header-admit
                         (make-stream-kslab-header-probe #t #t 1 64 -1 4096)))
             (d-size   (streaming-kslab-header-admit
                         (make-stream-kslab-header-probe #t #t 1 200 64 4096)))
             (d-over   (streaming-kslab-header-admit
                         (make-stream-kslab-header-probe #t #t 1 (+ 64 8192) 8192 4096))))
        (check (stream-kslab-header-decision-admit? d-big) => #t)
        (check (stream-kslab-header-decision-alloc-bytes d-big) => 8388608)
        (check (stream-kslab-header-decision-chunk-bytes d-big) => +kslab-stream-chunk-cap+)
        (check (stream-kslab-header-decision-chunk-bytes d-cap-over) => +kslab-stream-chunk-cap+)
        (check (stream-kslab-header-decision-chunk-bytes d-cap-mid) => 16384)
        (check (stream-kslab-header-decision-admit? d-sml) => #t)
        (check (stream-kslab-header-decision-chunk-bytes d-sml) => 512)
        (check (stream-kslab-header-decision-admit? d-zero) => #t)
        (check (stream-kslab-header-decision-chunk-bytes d-zero) => 1)
        (for-each
          (lambda (pair)
            (let ((d (car pair)) (rsn (cdr pair)))
              (check (stream-kslab-header-decision-admit? d) => #f)
              (check (stream-kslab-header-decision-reason d) => rsn)
              (check (stream-kslab-header-decision-alloc-bytes d) => 0)))
          (list (cons d-nonreg 'non-regular-or-symlink-rejected)
                (cons d-magic  'kontslb-magic-mismatch)
                (cons d-ver    'kontslb-version-mismatch)
                (cons d-trunc  'kontslb-truncated-header)
                (cons d-neg    'kontslb-negative-payload-len)
                (cons d-size   'kontslb-file-size-mismatch)
                (cons d-over   'kontslb-exceeds-max-slab-bytes)))))

    (test-case "causal-lookahead-select-candidate enforces defeat, resident, and budget bounds"
      (let* ((edges '(("e-cur" . "e-cur")
                      ("e-cur" . "e-def")
                      ("e-cur" . "e-res")
                      ("e-cur" . "e-big")
                      ("e-cur" . "e-ok")
                      ("other" . "e-x")))
             (sizes '(("e-def" . 1024) ("e-res" . 1024) ("e-big" . 9000) ("e-ok" . 2048)))
             ;; Admits e-ok after skipping self, defeated, resident, oversized
             (p-ok (causal-lookahead-pick-candidate
                     CausalLookaheadPrefetchPolicy.
                     "e-cur" edges '("e-res") '("e-def") sizes 4096 4096 0))
             ;; No outgoing edge
             (p-none (causal-lookahead-select-candidate
                       "e-missing" edges '() '() sizes 4096 4096 0))
             ;; Only defeated outgoing
             (p-def (causal-lookahead-select-candidate
                      "e-cur" '(("e-cur" . "e-def")) '() '("e-def") sizes 4096 4096 0))
             ;; Only resident outgoing
             (p-res (causal-lookahead-select-candidate
                      "e-cur" '(("e-cur" . "e-res")) '("e-res") '() sizes 4096 4096 0))
             ;; Oversized via active + est > max-host, or missing size (est <= 0)
             (p-host (causal-lookahead-select-candidate
                       "e-cur" '(("e-cur" . "e-ok")) '() '() sizes 4096 3000 1500))
             (p-zero (causal-lookahead-select-candidate
                       "e-cur" '(("e-cur" . "e-nosize")) '() '() sizes 4096 4096 0))
             ;; Self-loop only -> no-admissible-causal-successor
             (p-self (causal-lookahead-select-candidate
                       "e-cur" '(("e-cur" . "e-cur")) '() '() sizes 4096 4096 0)))
        (check (causal-lookahead-candidate-plan-launch? p-ok) => #t)
        (check (causal-lookahead-candidate-plan-candidate-entity-id p-ok) => "e-ok")
        (check (causal-lookahead-candidate-plan-est-slab-bytes p-ok) => 2048)
        (check (causal-lookahead-candidate-plan-speculative-gpu-bytes p-ok) => 0)
        (check (causal-lookahead-candidate-plan-reason p-none) => 'no-causal-outgoing-edge)
        (check (causal-lookahead-candidate-plan-reason p-def) => 'causal-successor-defeated-rejected)
        (check (causal-lookahead-candidate-plan-reason p-res) => 'causal-successor-already-tier1-resident)
        (check (causal-lookahead-candidate-plan-reason p-host) => 'causal-successor-exceeds-budget-rejected)
        (check (causal-lookahead-candidate-plan-reason p-zero) => 'causal-successor-exceeds-budget-rejected)
        (check (causal-lookahead-candidate-plan-reason p-self) => 'no-admissible-causal-successor)))

    (test-case "causal-lookahead-evaluate-promotion enforces all 7 axes, freshness, and GPU-zero"
      (let* ((q (%mk-pf-query))
             (q-gdn0 (%mk-pf-query gdn?: #t exp-recur: 0))
             (f-ok (%mk-pf-fence))
             (p-hit (causal-lookahead-evaluate-promote
                      CausalLookaheadPrefetchPolicy. 'ready f-ok 5 q #f)))
        (check (causal-prefetch-promotion-plan-decision p-hit) => 'promote-zero-fg-io)
        (check (causal-prefetch-promotion-plan-fg-disk-read-bytes p-hit) => 0)
        (check (causal-prefetch-promotion-plan-fg-sha256-bytes p-hit) => 0)
        (check (causal-prefetch-promotion-plan-speculative-gpu-bytes p-hit) => 0)
        (check (causal-prefetch-promotion-plan-reason
                 (causal-lookahead-evaluate-promotion 'empty f-ok 5 q #f)) => 'prefetch-slot-empty)
        (check (causal-prefetch-promotion-plan-reason
                 (causal-lookahead-evaluate-promotion 'ready #f 5 q #f)) => 'prefetch-slot-empty)
        (check (causal-prefetch-promotion-plan-reason
                 (causal-lookahead-evaluate-promotion 'ready (%mk-pf-fence gpu: 1) 5 q #f))
               => 'prefetch-gpu-zero-invariant-violated)
        (check (causal-prefetch-promotion-plan-reason
                 (causal-lookahead-evaluate-promotion 'ready (%mk-pf-fence gen: 4) 5 q #f))
               => 'prefetch-generation-stale)
        (check (causal-prefetch-promotion-plan-decision
                 (causal-lookahead-evaluate-promotion 'ready (%mk-pf-fence entity: "e-other") 5 q #f))
               => 'discard-mispredicted)
        (check (causal-prefetch-promotion-plan-reason
                 (causal-lookahead-evaluate-promotion 'in-flight f-ok 5 q #f))
               => 'prefetch-still-in-flight)
        (check (causal-prefetch-promotion-plan-reason
                 (causal-lookahead-evaluate-promotion 'ready f-ok 5 q #t))
               => 'prefetch-entity-defeated-inflight)
        (check (causal-prefetch-promotion-plan-reason
                 (causal-lookahead-evaluate-promotion 'ready (%mk-pf-fence sha-ok?: #f) 5 q #f))
               => 'prefetch-sha256-unverified)
        (check (causal-prefetch-promotion-plan-reason
                 (causal-lookahead-evaluate-promotion 'ready (%mk-pf-fence hdr-ok?: #f) 5 q #f))
               => 'prefetch-emkv2-header-invalid)
        (check (causal-prefetch-promotion-plan-reason
                 (causal-lookahead-evaluate-promotion 'ready (%mk-pf-fence model: "m-2") 5 q #f))
               => 'prefetch-model-digest-mismatch)
        (check (causal-prefetch-promotion-plan-reason
                 (causal-lookahead-evaluate-promotion 'ready (%mk-pf-fence arch: 8) 5 q #f))
               => 'prefetch-arch-fp-mismatch)
        (check (causal-prefetch-promotion-plan-reason
                 (causal-lookahead-evaluate-promotion 'ready (%mk-pf-fence dtype: "int8") 5 q #f))
               => 'prefetch-kv-dtype-mismatch)
        (check (causal-prefetch-promotion-plan-reason
                 (causal-lookahead-evaluate-promotion 'ready (%mk-pf-fence tenant: "t-2") 5 q #f))
               => 'prefetch-tenant-mismatch)
        (check (causal-prefetch-promotion-plan-reason
                 (causal-lookahead-evaluate-promotion 'ready (%mk-pf-fence epoch: 2) 5 q #f))
               => 'prefetch-graph-epoch-stale)
        (check (causal-prefetch-promotion-plan-reason
                 (causal-lookahead-evaluate-promotion 'ready (%mk-pf-fence tsha: "sha-2") 5 q #f))
               => 'prefetch-tokens-sha256-mismatch)
        (check (causal-prefetch-promotion-plan-reason
                 (causal-lookahead-evaluate-promotion 'ready (%mk-pf-fence recur: 12) 5 q #f))
               => 'prefetch-recur-buf-count-mismatch)
        (check (causal-prefetch-promotion-plan-reason
                 (causal-lookahead-evaluate-promotion 'ready (%mk-pf-fence recur: 0) 5 q-gdn0 #f))
               => 'prefetch-gdn-missing-recurrent-state)
        (check (pair? (causal-lookahead-policy-slot-dependencies)) => #t)
        (check (.@ CausalLookaheadPrefetchPolicy. gpu-zero-speculative-prefetch?) => #t)))))
