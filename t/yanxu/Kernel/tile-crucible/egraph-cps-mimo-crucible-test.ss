;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Red-Blue Formal Falsification & Executable Prototype Test Suite for RFC-0005 (01.05):
;;; Four-Dimensional High-Dimensional Inference Leap (`egraph-cps-mimo-crucible-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        "../../../../kernel/tile-crucible/egraph-cps-mimo-crucible.ss")

(export egraph-cps-mimo-crucible-test)

(def (even-canonical-norm tok)
  (* (quotient tok 2) 2))

(def egraph-cps-mimo-crucible-test
  (test-suite "RFC-0005 Four-Dimensional High-Dimensional Inference Crucible & Red-Blue Closures"

    (test-case "Dim I-A: Super-Block Directed Affine Interval Strictly Tighter Than Isotropic CS & 0-ULP Skip"
      (let* ((q-vec    (f32vector 2.0 -2.0 2.0 -2.0))
             (k-min    (f32vector 1.0  4.0 1.0  4.0))
             (k-max    (f32vector 3.0  7.0 3.0  7.0))
             (bounds   (compute-directed-affine-vs-isotropic-upper q-vec k-min k-max)))
        (check (< (.@ bounds directed-affine-upper) (.@ bounds isotropic-cs-upper)) => #t)
        (check (< (.@ bounds directed-affine-upper) 0.0) => #t)
        (check (> (.@ bounds isotropic-cs-upper) 20.0) => #t))

      ;; Positive 0-ULP V-Block DRAM Skip when |O| >= 0.5 and cumulative bound <= 2^-26 |O|
      (let* ((q-vec    (f32vector 1.0 -1.0 1.0 -1.0))
             (k-min    (f32vector -6.0 5.0 -6.0 5.0))
             (k-max    (f32vector -5.0 6.0 -5.0 6.0))
             (kr       (f32vector -5.5 5.5 -5.5 5.5))
             (vr       (f32vector 0.75 -0.5 0.25 1.0))
             (k-rows   (make-list 32 kr))
             (v-rows   (make-list 32 vr))
             (o-run    (f32vector 1.5 -2.0 1.25 3.0))
             (step-res (execute-super-affine-attention-step
                        q-vec k-rows v-rows k-min k-max 1.0
                        4.0 o-run 4 #t #f)))
        (check (.@ step-res skipped-v-dram?) => #t)
        (check (.@ step-res gate-reason) => 'annihilated-strict-zero-ulp)
        (check (.@ step-res bit-exact-f32?) => #t))

      ;; Red-Team Falsification Gap 1A-i: Sign-cancelled O_running == 0.0f with gap == -18.1 <= -18.0
      ;; Naive -18.0 conjecture skips & breaks 0-ULP; Blue-Team Floor Guard blocks skip & keeps 0-ULP!
      (let* ((q-vec     (f32vector 1.0 0.0 0.0 0.0))
             (k-min     (f32vector -18.2 0.0 0.0 0.0))
             (k-max     (f32vector -18.1 0.0 0.0 0.0))
             (kr        (f32vector -18.1 0.0 0.0 0.0))
             (vr        (f32vector 1.0   1.0 1.0 1.0))
             (k-rows    (make-list 32 kr))
             (v-rows    (make-list 32 vr))
             (o-cancel  (f32vector 0.0 1.5 1.5 1.5))
             (naive-res (execute-super-affine-attention-step
                         q-vec k-rows v-rows k-min k-max 1.0
                         0.0 o-cancel 1 #t #t))
             (blue-res  (execute-super-affine-attention-step
                         q-vec k-rows v-rows k-min k-max 1.0
                         0.0 o-cancel 1 #t #f)))
        (check (.@ naive-res skipped-v-dram?) => #t)
        (check (.@ naive-res bit-exact-f32?) => #f) ; Falsified! 0.0f != 32 * exp(-18.1)
        (check (.@ blue-res skipped-v-dram?) => #f)
        (check (.@ blue-res gate-reason) => 'blocked-by-floor-or-quarter-ulp)
        (check (.@ blue-res bit-exact-f32?) => #t))

      ;; Red-Team Falsification Gap 1A-ii: FP16 rounding midpoint tie hazard blocks unsafe skip
      (let* ((q-vec   (f32vector 1.0 -1.0 1.0 -1.0))
             (k-min   (f32vector -8.0 7.0 -8.0 7.0))
             (k-max   (f32vector -7.0 8.0 -7.0 8.0))
             (o-run   (f32vector 1.5 1.5 1.5 1.5))
             (tie-res (evaluate-super-affine-ieee-annihilation
                       q-vec k-min k-max 1.0 0.0 o-run 2 #f #f)))
        (check (.@ tie-res skip-v-block?) => #f)
        (check (.@ tie-res reason) => 'blocked-by-fp-midpoint-tie-guard)))

    (test-case "Dim I-B: Idempotent Canonical Quotient-Space 3.0x Wave Gain & Byzantine Parity"
      (let* ((draft-can  '(10 20 30 40 50 60))
             (target-syn '(10 21 31 40 51 61))
             (kls        '(0  12 18 0  15 11))
             (strict-r   (verify-idempotent-quotient-wave
                          'strict-bit-zero-ulp even-canonical-norm draft-can target-syn kls 50))
             (quot-node1 (verify-idempotent-quotient-wave
                          'canonical-quotient-zero-ulp even-canonical-norm draft-can target-syn kls 50))
             (quot-node2 (verify-idempotent-quotient-wave
                          'canonical-quotient-zero-ulp even-canonical-norm draft-can '(11 20 31 41 50 61) kls 50))
             ;; Red-Team Gap 1B: Non-idempotent raw draft token 21 != N(21)=20
             (bad-raw    (verify-idempotent-quotient-wave
                          'canonical-quotient-zero-ulp even-canonical-norm '(10 21 30) '(10 21 30) '(0 0 0) 50)))
        (check (.@ strict-r accepted-count) => 2)
        (check (.@ quot-node1 status) => 'admitted-canonical-quotient-chain)
        (check (.@ quot-node1 accepted-count) => 6) ; 3.0x tok/wave over strict syntactic match!
        (check (equal? (.@ quot-node1 kv-state-tokens) (.@ quot-node1 transcript-tokens)) => #t)
        ;; Distributed Byzantine consensus nodes converge to identical state hash!
        (check (= (.@ quot-node1 byzantine-state-digest) (.@ quot-node2 byzantine-state-digest)) => #t)
        ;; Raw non-canonical draft token rejected fail-closed!
        (check (.@ bad-raw status) => 'non-idempotent-raw-draft-rejected)
        (check (.@ bad-raw accepted-count) => 0)))

    (test-case "Dim II & IV-B: Ordered-Spine 0-ULP POO E-Graph Saturation -> CPS Persistent Megakernel VM"
      ;; Live IEEE-754 f32 non-associativity proof witness
      (let ((w (witness-ieee-f32-non-associativity)))
        (check (.@ w strictly-unequal?) => #t))

      (let ((eg (make-ordered-tile-egraph)))
        ;; Non-0-ULP algebraic rewrites rejected fail-closed
        (check (.@ (egraph-propose-rewrite! eg 'fp-reassociate-reduction) admitted?) => #f)
        (check (.@ (egraph-propose-rewrite! eg 'unguarded-fma-contraction) admitted?) => #f)
        (check (.@ (egraph-propose-rewrite! eg 'fuse-rmsnorm-into-ordered-mma) admitted?) => #t)

        ;; Construct multi-family hybrid layer AST (GDN -> RMSNorm+MMA -> GQA -> MoE)
        (let* ((ast '(moe-routed-ffn
                      spine-moe-k
                      (gqa-super-attn
                       spine-attn-seq
                       (gdn-wy-recurrence
                        spine-gdn-wy
                        (tile-mma-ordered
                         spine-qkv-k
                         row-major
                         (prologue-rmsnorm (tile-load x-act row-major 24 4096) 22 4096)
                         (tile-load w-qkv row-major 24 8192)
                         44
                         12288)
                        48
                        16384)
                       52
                       24576)
                      54
                      24576))
               (root-id  (egraph-add-expr! eg ast))
               (pre-best (egraph-extract-best eg root-id))
               (merges   (egraph-saturate-ordered-zero-ulp! eg))
               (pst-best (egraph-extract-best eg root-id)))
          (check (>= merges 3) => #t)
          (check (< (.@ pst-best cost) (.@ pre-best cost)) => #t)

          ;; Apple M2 Pro (19 cores, K_res=2 -> 38 TGs, no setmaxnreg): partitions into zero-spill super-stages
          (let ((metal-mk (compile-egraph-to-cps-megakernel
                           eg root-id 19 2 38 #f #t 3 64 1280)))
            (check (.@ metal-mk admitted?) => #t)
            (check (>= (.@ metal-mk super-stage-count) 3) => #t)
            (check (.@ metal-mk fence-protocol) => 'msl-coherent-device-release-acquire)
            (check (.@ metal-mk stage-ticket-start) => 192)
            (check (.@ metal-mk stage-ticket-complete) => 256))

          ;; Hopper/Blackwell (supports PTX setmaxnreg): unified 1-stage whole-wave CPS Megakernel
          (let ((cuda-mk (compile-egraph-to-cps-megakernel
                          eg root-id 132 2 264 #t #t 3 64 950)))
            (check (.@ cuda-mk admitted?) => #t)
            (check (.@ cuda-mk super-stage-count) => 1))

          ;; Red-Team Falsifications Gap 2A/2B/2C:
          (check (.@ (compile-egraph-to-cps-megakernel eg root-id 19 2 64 #f #t 3 64 1280) reason)
                 => 'metal-watchdog-oversubscribed-spin-rejected)
          (check (.@ (compile-egraph-to-cps-megakernel eg root-id 19 2 38 #f #f 3 64 1280) reason)
                 => 'agx-missing-coherent-device-fence-rejected)
          (check (.@ (compile-egraph-to-cps-megakernel eg root-id 19 2 38 #f #t 3 64 1900) reason)
                 => 'vsync-microquantum-budget-exceeded)

          ;; Oversized 72-reg stage rejected on Metal
          (let* ((eg-spill (make-ordered-tile-egraph))
                 (bad-root (egraph-add-expr! eg-spill '(moe-routed-ffn spine-bad (tile-load x row-major 20 4096) 72 16384))))
            (check (.@ (compile-egraph-to-cps-megakernel eg-spill bad-root 19 2 38 #f #t 1 32 1100) reason)
                   => 'metal-register-or-sram-envelope-exceeded))

          ;; Ticketed-epoch AGX ring handoff blocks epoch-1 ABA alias & missing fence
          (check (verify-agx-ticketed-ring-handoff 4 64 4 64 #t) => #t)
          (check (verify-agx-ticketed-ring-handoff 4 64 3 64 #t) => #f)
          (check (verify-agx-ticketed-ring-handoff 4 64 4 64 #f) => #f))))

    (test-case "Dim III: Phase-Split Masked MIMO 8x8 Dark-Slot Multiplexing (0.00 GB Extra DRAM)"
      (let ((dense-ok (schedule-phase-split-mimo-wave 'dense-projection 2 3 1 2 0 #b0011 #b0111))
            (attn-ok  (schedule-phase-split-mimo-wave 'attention-or-gdn 2 5 1 0 0 #b0011 #b0111))
            (moe-ok   (schedule-phase-split-mimo-wave 'routed-moe 2 3 1 2 0 #b0011 #b0111))
            ;; Red-Team Gap 3A: Alien-session KV in Attention
            (bad-kv   (schedule-phase-split-mimo-wave 'attention-or-gdn 2 3 0 0 3 #b0011 #b0111))
            (bad-al   (schedule-phase-split-mimo-wave 'attention-or-gdn 2 3 0 2 0 #b0011 #b0111))
            ;; Red-Team Gap 3B: Off-spine MoE expert (#b1000 not in #b0111 -> +100.4 MB stall)
            (bad-moe  (schedule-phase-split-mimo-wave 'routed-moe 2 3 0 2 0 #b1001 #b0111)))
        (check (.@ dense-ok admitted?) => #t)
        (check (.@ dense-ok matrix-utilization-pct) => 100.0)
        (check (.@ dense-ok extra-weight-dram-bytes) => 0)
        (check (.@ attn-ok admitted?) => #t)
        (check (.@ attn-ok matrix-utilization-pct) => 100.0)
        (check (.@ attn-ok extra-alien-kv-dram-bytes) => 0)
        (check (.@ moe-ok admitted?) => #t)
        (check (.@ moe-ok extra-off-spine-moe-bytes) => 0)
        (check (.@ bad-kv admitted?) => #f)
        (check (.@ bad-kv reason) => 'mimo-alien-session-kv-thrash-rejected)
        (check (.@ bad-al admitted?) => #f)
        (check (.@ bad-al reason) => 'mimo-attention-phase-masks-alien-rows)
        (check (.@ bad-moe admitted?) => #f)
        (check (.@ bad-moe reason) => 'mimo-off-spine-moe-expert-rejected)))

    (test-case "Dim IV-A: Non-Prefix < 256 B Byzantine Epistemic Trace-JIT Cartridge Gate"
      (check (.@ (admit-epistemic-trace-cartridge 184 0 16 #t) admitted?) => #t)
      (check (.@ (admit-epistemic-trace-cartridge 320 0 16 #t) reason) => 'trace-cartridge-size-exceeded)
      (check (.@ (admit-epistemic-trace-cartridge 184 2 16 #t) reason) => 'trace-cartridge-raw-prompt-leak-rejected)
      (check (.@ (admit-epistemic-trace-cartridge 184 0 3  #t) reason) => 'trace-cartridge-k-anonymity-insufficient)
      (check (.@ (admit-epistemic-trace-cartridge 184 0 16 #f) reason) => 'trace-cartridge-unverified-splice-rejected))))

(export run-four-dim-crucible-red-blue-verification!)

(def (assert-eq! label actual expected)
  (unless (equal? actual expected)
    (error "RFC-0005 prototype assertion failed" label actual expected)))

(def (run-four-dim-crucible-red-blue-verification!)
  (let* ((q-vec    (f32vector 2.0 -2.0 2.0 -2.0))
         (k-min    (f32vector 1.0  4.0 1.0  4.0))
         (k-max    (f32vector 3.0  7.0 3.0  7.0))
         (bounds   (compute-directed-affine-vs-isotropic-upper q-vec k-min k-max))
         (q2       (f32vector 1.0 -1.0 1.0 -1.0))
         (kmin2    (f32vector -6.0 5.0 -6.0 5.0))
         (kmax2    (f32vector -5.0 6.0 -5.0 6.0))
         (kr2      (f32vector -5.5 5.5 -5.5 5.5))
         (vr2      (f32vector 0.75 -0.5 0.25 1.0))
         (o-run    (f32vector 1.5 -2.0 1.25 3.0))
         (pos-step (execute-super-affine-attention-step
                    q2 (make-list 32 kr2) (make-list 32 vr2)
                    kmin2 kmax2 1.0 4.0 o-run 4 #t #f))
         (qc       (f32vector 1.0 0.0 0.0 0.0))
         (kminc    (f32vector -18.2 0.0 0.0 0.0))
         (kmaxc    (f32vector -18.1 0.0 0.0 0.0))
         (krc      (f32vector -18.1 0.0 0.0 0.0))
         (vrc      (f32vector 1.0   1.0 1.0 1.0))
         (oc       (f32vector 0.0 1.5 1.5 1.5))
         (naive-r  (execute-super-affine-attention-step
                    qc (make-list 32 krc) (make-list 32 vrc)
                    kminc kmaxc 1.0 0.0 oc 1 #t #t))
         (blue-r   (execute-super-affine-attention-step
                    qc (make-list 32 krc) (make-list 32 vrc)
                    kminc kmaxc 1.0 0.0 oc 1 #t #f))
         (tie-r    (evaluate-super-affine-ieee-annihilation
                    q2 kmin2 kmax2 1.0 4.0 o-run 4 #f #f)))
    (assert-eq! 'affine-tighter (< (.@ bounds directed-affine-upper) (.@ bounds isotropic-cs-upper)) #t)
    (assert-eq! 'pos-skip (.@ pos-step skipped-v-dram?) #t)
    (assert-eq! 'pos-bit-exact (.@ pos-step bit-exact-f32?) #t)
    (assert-eq! 'naive-leaks-ulp (.@ naive-r bit-exact-f32?) #f)
    (assert-eq! 'blue-blocks-cancel (.@ blue-r skipped-v-dram?) #f)
    (assert-eq! 'blue-preserves-ulp (.@ blue-r bit-exact-f32?) #t)
    (assert-eq! 'tie-guard-blocks (.@ tie-r reason) 'blocked-by-fp-midpoint-tie-guard)

    (let* ((draft-can  '(10 20 30 40 50 60))
           (target-syn '(10 21 31 40 51 61))
           (kls        '(0  12 18 0  15 11))
           (strict-r   (verify-idempotent-quotient-wave
                        'strict-bit-zero-ulp even-canonical-norm draft-can target-syn kls 50))
           (quot-n1    (verify-idempotent-quotient-wave
                        'canonical-quotient-zero-ulp even-canonical-norm draft-can target-syn kls 50))
           (quot-n2    (verify-idempotent-quotient-wave
                        'canonical-quotient-zero-ulp even-canonical-norm draft-can '(11 20 31 41 50 61) kls 50))
           (bad-raw    (verify-idempotent-quotient-wave
                        'canonical-quotient-zero-ulp even-canonical-norm '(10 21 30) '(10 21 30) '(0 0 0) 50)))
      (assert-eq! 'strict-count (.@ strict-r accepted-count) 2)
      (assert-eq! 'quotient-count (.@ quot-n1 accepted-count) 6)
      (assert-eq! 'byzantine-hash-parity
                  (= (.@ quot-n1 byzantine-state-digest) (.@ quot-n2 byzantine-state-digest)) #t)
      (assert-eq! 'non-idempotent-rejected (.@ bad-raw status) 'non-idempotent-raw-draft-rejected)

      (let* ((f32-wit (witness-ieee-f32-non-associativity))
             (eg      (make-ordered-tile-egraph))
             (ast     '(moe-routed-ffn
                        spine-moe-k
                        (gqa-super-attn
                         spine-attn-seq
                         (gdn-wy-recurrence
                          spine-gdn-wy
                          (tile-mma-ordered
                           spine-qkv-k
                           row-major
                           (prologue-rmsnorm (tile-load x-act row-major 24 4096) 22 4096)
                           (tile-load w-qkv row-major 24 8192)
                           44
                           12288)
                          48
                          16384)
                         52
                         24576)
                        54
                        24576))
             (root-id  (egraph-add-expr! eg ast))
             (pre-best (egraph-extract-best eg root-id))
             (merges   (egraph-saturate-ordered-zero-ulp! eg))
             (pst-best (egraph-extract-best eg root-id))
             (metal-mk (compile-egraph-to-cps-megakernel eg root-id 19 2 38 #f #t 3 64 1280))
             (cuda-mk  (compile-egraph-to-cps-megakernel eg root-id 132 2 264 #t #t 3 64 950)))
        (assert-eq! 'ieee-non-assoc (.@ f32-wit strictly-unequal?) #t)
        (assert-eq! 'reassoc-blocked (.@ (egraph-propose-rewrite! eg 'fp-reassociate-reduction) admitted?) #f)
        (assert-eq! 'fma-blocked (.@ (egraph-propose-rewrite! eg 'unguarded-fma-contraction) admitted?) #f)
        (assert-eq! 'egraph-cost-improved (< (.@ pst-best cost) (.@ pre-best cost)) #t)
        (assert-eq! 'metal-mk-admitted (.@ metal-mk admitted?) #t)
        (assert-eq! 'cuda-mk-single (.@ cuda-mk super-stage-count) 1)
        (assert-eq! 'watchdog-blocked
                    (.@ (compile-egraph-to-cps-megakernel eg root-id 19 2 64 #f #t 3 64 1280) reason)
                    'metal-watchdog-oversubscribed-spin-rejected)
        (assert-eq! 'fence-blocked
                    (.@ (compile-egraph-to-cps-megakernel eg root-id 19 2 38 #f #f 3 64 1280) reason)
                    'agx-missing-coherent-device-fence-rejected)
        (assert-eq! 'aba-blocked (verify-agx-ticketed-ring-handoff 4 64 3 64 #t) #f)

        (let ((dense-m (schedule-phase-split-mimo-wave 'dense-projection 2 3 1 2 0 #b0011 #b0111))
              (attn-m  (schedule-phase-split-mimo-wave 'attention-or-gdn 2 5 1 0 0 #b0011 #b0111))
              (moe-m   (schedule-phase-split-mimo-wave 'routed-moe 2 3 1 2 0 #b0011 #b0111))
              (bad-kv  (schedule-phase-split-mimo-wave 'attention-or-gdn 2 3 0 0 3 #b0011 #b0111))
              (bad-moe (schedule-phase-split-mimo-wave 'routed-moe 2 3 0 2 0 #b1001 #b0111))
              (cart-ok (admit-epistemic-trace-cartridge 184 0 16 #t))
              (cart-bad (admit-epistemic-trace-cartridge 184 0 16 #f)))
          (assert-eq! 'mimo-dense-util (.@ dense-m matrix-utilization-pct) 100.0)
          (assert-eq! 'mimo-attn-util (.@ attn-m matrix-utilization-pct) 100.0)
          (assert-eq! 'mimo-moe-zero-dram (.@ moe-m extra-off-spine-moe-bytes) 0)
          (assert-eq! 'mimo-kv-blocked (.@ bad-kv reason) 'mimo-alien-session-kv-thrash-rejected)
          (assert-eq! 'mimo-moe-blocked (.@ bad-moe reason) 'mimo-off-spine-moe-expert-rejected)
          (assert-eq! 'cart-admitted (.@ cart-ok admitted?) #t)
          (assert-eq! 'cart-unverified-blocked (.@ cart-bad reason) 'trace-cartridge-unverified-splice-rejected)
          (list 'FOUR_DIM_SCHEME_PROTOTYPE_VERIFIED
                (cons 'affine-vs-isotropic (list (.@ bounds directed-affine-upper) (.@ bounds isotropic-cs-upper)))
                (cons 'quotient-wave-gain (list (.@ strict-r accepted-count) '-> (.@ quot-n1 accepted-count)))
                (cons 'egraph-merges-and-cost (list merges (.@ pre-best cost) '-> (.@ pst-best cost)))
                (cons 'metal-vs-cuda-super-stages (list (.@ metal-mk super-stage-count) (.@ cuda-mk super-stage-count)))
                (cons 'mimo-utilization-pct (.@ dense-m matrix-utilization-pct))))))))
