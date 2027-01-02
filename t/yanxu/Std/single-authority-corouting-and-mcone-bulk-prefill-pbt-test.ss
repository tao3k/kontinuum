;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Refutation Tests (`ND-9a..9e`):
;;; Single-Authority MoE Co-Routing Non-Stacking, Host-Slab Jacobi Lookahead
;;; Expert Confinement, M-Cone Multi-Lane Bulk Suffix Prefill & Zero-CPU Blit
;;; Scatter, Pool-Free Tight-MoE Tail-Verify Co-Routing, and Symmetric MAP
;;; Prior-Confirmation Style Hysteresis
;;; (`t/yanxu/Std/single-authority-corouting-and-mcone-bulk-prefill-pbt-test.ss`).

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/single-authority-corouting-and-mcone-bulk-prefill)

(export single-authority-corouting-and-mcone-bulk-prefill-pbt-test)

(def single-authority-corouting-and-mcone-bulk-prefill-pbt-test
  (test-suite "ND-9a..9e Single-Authority Co-Routing & M-Cone Bulk Prefill PBT"

    (test-case "ND-9a: Single-authority bypass prevents GPU/host double-pruning & RED-NEG-ND9-1"
      (check (nd9-gpu-corouter-admissible? #t 3)  => #f)
      (check (nd9-gpu-corouter-admissible? #t 16) => #f)
      (check (nd9-gpu-corouter-admissible? #f 3)  => #t)
      (check (nd9-gpu-corouter-admissible? #f 16) => #t)
      (check (nd9-gpu-corouter-admissible? #f 2)  => #f)
      (check (nd9-gpu-corouter-admissible? #f 17) => #f)
      ;; RED-NEG-ND9-1: stacked 85% * 80% breaches 80% certified floor (52428)
      (check (< (nd9-composed-mass-floor-q16 55705 +nd9-certified-floor-q16+)
                +nd9-certified-floor-q16+) => #t)
      ;; Arbitrated single-authority preserves >= certified floor
      (check (>= (nd9-composed-mass-floor-q16
                   (nd9-arbitrated-gpu-floor-q16 #t 55705) +nd9-certified-floor-q16+)
                 +nd9-certified-floor-q16+) => #t))

    (test-case "ND-9b: Host-slab lookahead confinement preserves 0-ULP V and zero extra experts"
      (check (nd9-lookahead-confinement-admissible? #t 2 16) => #t)
      (check (nd9-lookahead-confinement-admissible? #t 0 16) => #f)
      (check (nd9-lookahead-confinement-admissible? #t 16 16) => #f)
      (let* ((B 4) (K 4) (E 128) (vc 2)
             (ids (u32vector 1 2 3 4  2 3 5 6  1 99 100 101  70 71 72 73))
             (ws  (f32vector 0.4 0.3 0.2 0.1  0.4 0.3 0.2 0.1  0.25 0.25 0.25 0.25  0.4 0.3 0.2 0.1))
             (v-ids-before (u32vector-copy ids))
             (v-ws-before  (f32vector-copy ws)))
        (let-values (((dr ren?) (nd9-confine-lookahead-rows-to-verify-union! B K E ids ws vc)))
          (check (> dr 0) => #t)
          (check ren? => #t)
          ;; V rows [0..vc) strictly 0-ULP bit-identical!
          (do ((i 0 (fx+ i 1))) ((fx>= i (fx* vc K)))
            (check (u32vector-ref ids i) => (u32vector-ref v-ids-before i))
            (check (fl= (f32vector-ref ws i) (f32vector-ref v-ws-before i)) => #t))
          ;; Every surviving lookahead expert in J = [vc..B) is strictly inside V = {1,2,3,4,5,6}!
          (do ((b vc (fx+ b 1))) ((fx>= b B))
            (let ((row-sum 0.0))
              (do ((k 0 (fx+ k 1))) ((fx>= k K))
                (let ((eid (u32vector-ref ids (fx+ (fx* b K) k)))
                      (w   (f32vector-ref ws (fx+ (fx* b K) k))))
                  (when (fx< eid E)
                    (check (and (memv eid '(1 2 3 4 5 6)) #t) => #t)
                    (set! row-sum (fl+ row-sum w)))))
              (check (fl< (flabs (fl- row-sum 1.0)) 1e-5) => #t))))))

    (test-case "ND-9c: M-Cone pure-attn tree scatter & hybrid-GDN reverse bulk gates"
      (check (nd9-mcone-tree-scatter-admissible? #f #f 2 2 26 23 13 1400 88 3072) => #t)
      (check (nd9-mcone-tree-scatter-admissible? #t #f 2 2 26 23 13 1400 88 3072) => #f)
      (check (nd9-mcone-tree-scatter-admissible? #f #f 2 2 20 30 15 24 88 3072) => #f)
      (check (nd9-mcone-tree-scatter-admissible? #f #f 2 2 35 30 15 1400 88 3072) => #f)
      (check (nd9-mcone-gdn-bulk-prefill-admissible? #t #f #t 2 2 13 1900 120 4096) => #t)
      (check (nd9-mcone-gdn-bulk-prefill-admissible? #t #f #t 2 3 13 1900 120 4096) => #f)
      (check (nd9-mcone-gdn-bulk-prefill-admissible? #t #t #t 2 2 13 1900 120 4096) => #f)
      (check (nd9-mcone-gdn-bulk-prefill-admissible? #t #f #t 4 4 3 900 120 4096) => #f))

    (test-case "ND-9d: Pool-free tight-MoE tail-verify gate, floor & ZeroUlp bypass"
      (check (nd9-tight-tail-verify-pool-free-admissible? #f 16076 16 29 48) => #t)
      (check (nd9-tight-tail-verify-pool-free-admissible? #f 0 16 29 48) => #f)
      (check (nd9-tight-tail-verify-pool-free-admissible? #t 16076 16 29 48) => #f)
      (check (nd9-tight-tail-verify-pool-free-admissible? #f 16076 1 29 48) => #f)
      (check (nd9-tight-tail-verify-pool-free-admissible? #f 16076 16 48 48) => #f)
      (check (nd9-tight-tail-row-floor-q16 16076 0 2) => +nd9-q16-one+)
      (check (nd9-tight-tail-row-floor-q16 16076 1 2) => +nd9-verify-floor-q16+)
      (check (nd9-tight-tail-row-floor-q16 0 5 2)     => +nd9-q16-one+)
      ;; Pool-invariance check across cold vs warm pool state
      (let* ((pool (create-pre-wired-pool-state 1 128 4 slice-bytes: 3345408 dense-and-kv-mib: 2005))
             (ids1 (u32vector 1 2 3 4  10 11 12 13  20 21 22 23))
             (ws1  (f32vector 0.5 0.3 0.15 0.05  0.5 0.3 0.15 0.05  0.5 0.3 0.15 0.05))
             (ids2 (u32vector-copy ids1))
             (ws2  (f32vector-copy ws1)))
        (nd9-dispatch-tight-moe-batch-prune! pool 0 3 4 128 ids1 ws1 16076 0 29 48 #f #f -1 0 2)
        (nd9-dispatch-tight-moe-batch-prune! pool 0 3 4 128 ids2 ws2 16076 29 29 48 #f #f -1 0 2)
        (check (equal? ids1 ids2) => #t)
        (check (equal? ws1 ws2) => #t)))

    (test-case "ND-9e: Symmetric MAP prior-confirmation hysteresis & POO contract"
      (check (nd9-prior-confirm-displace? #f 0 1) => #f)
      (check (nd9-prior-confirm-displace? #f 1 1) => #f)
      (check (nd9-prior-confirm-displace? #f 2 1) => #t)
      (check (nd9-prior-confirm-displace? #t 1 1) => #t)
      (check (.@ SingleAuthorityMconeNoDecodePolicy. policy-name)
             => 'single-authority-corouting-and-mcone-bulk-prefill-nd-9a-9e)
      (check (.@ SingleAuthorityMconeNoDecodePolicy. default-prior-weight) => 1))))
