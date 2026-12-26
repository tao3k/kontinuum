;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Pure Parameterized Tier-1 `Std.Lease` Laws,
;;; L1 Dynamic Config (`json-proto` + `ProtoRecord`), Composable POO Mixins,
;;; Phase-Stratified Certificates, Live-Hot-Gated Short-FPV Single-CB Admission,
;;; Non-Slab Query-Prefill OOPP, Think->Answer Convergence Collapse, Delta
;;; Drafter Seeding, Boilerplate Overlay Suppression, & Headroom-Safe Pre-Mount
;;; Caps (`EpistemicCollapseThinkOoppSafety.lean`).

(import :std/test
        (only-in :clan/poo/object .@ .o .ref .all-slots)
        (only-in :tao3k/kontinuum/profiles/inference/json-proto-codec proto-compose)
        :tao3k/kontinuum/std/lease/slab-residency-single-cb-closure
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp
        :tao3k/kontinuum/runtime/wavefront/wavefront-residency-algebra
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-overlay-loader
                 expert-find-free-t1-slot)
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-slab-hot-reload
                 expert-slab-b1-safe-floor-q16)
        :tao3k/kontinuum/runtime/epistemic-collapse/features/think-oopp/policy
        :tao3k/kontinuum/runtime/epistemic-collapse/features/think-oopp/controller
        :tao3k/kontinuum/runtime/epistemic-collapse/features/think-oopp/live-stream-adapter
        :tao3k/kontinuum/runtime/residency/epistemic-hierarchical-kv-folder
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-cut
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ZeroUlpExactCert. ArgmaxInvariantCert. BoundedKlCert.))

(export epistemic-collapse-think-oopp-pbt-test)

(def epistemic-collapse-think-oopp-pbt-test
  (test-suite "Epistemic Collapse Think/Prefill/OOPP Unified Safety PBT"
    (test-case "L1 Dynamic Config contract and composable POO mixins"
      (let ((sp (current-epistemic-collapse-think-oopp-spec)))
        (check (.@ sp policy-id) => 'epistemic-collapse-think-oopp)
        (check (.@ sp allow-think-bkl) => #t)
        (check (.@ sp think-bkl-min-cap-pct) => 28)
        (check (.@ sp think-exact-min-cap-pct) => 75)
        (check (.@ sp short-fpv-min-live-hot-pct) => 42)
        (check (.@ sp premount-full-envelope-fill-cap) => 56)
        (check (.@ sp sediment-persist-topk-per-layer) => 64)
        (check (.@ sp over-ram-max-cap-pct) => 50)
        (check (.@ sp near-ram-max-cap-pct) => 72)
        (check (.@ sp over-ram-premount-max-cap) => 16)
        (check (.@ sp query-oopp-min-gqa-tokens) => 64)
        (check (.@ sp query-oopp-min-rec-tokens) => 128)
        (check (.@ sp premount-headroom-floor-mib) => 4096))
      ;; Mixin specialization via dynamic parameterization (`with-epistemic-collapse-think-oopp-spec`)
      (with-epistemic-collapse-think-oopp-spec
        StrictExactThinkOoppMixin.
        (lambda ()
          (check (.@ (current-epistemic-collapse-think-oopp-spec) allow-think-bkl) => #f)
          (check (.@ (current-epistemic-collapse-think-oopp-spec) think-max-budget-tokens) => 64)))
      (with-epistemic-collapse-think-oopp-spec
        AggressiveThinkCollapseMixin.
        (lambda ()
          (let ((sp (current-epistemic-collapse-think-oopp-spec)))
            (check (.@ sp think-min-floor-tokens) => 12)
            (check (.@ sp think-min-post-ground-tokens) => 4)
            (check (.@ sp think-max-budget-tokens) => 48))))
      (with-epistemic-collapse-think-oopp-spec
        ConservativeUmaPremountMixin.
        (lambda ()
          (let ((sp (current-epistemic-collapse-think-oopp-spec)))
            (check (.@ sp premount-headroom-floor-mib) => 6144)
            (check (.@ sp premount-slack-divisor) => 6)
            (check (.@ sp premount-tight-max-cap) => 2))))
      ;; Restored automatically outside dynamic scope
      (check (.@ (current-epistemic-collapse-think-oopp-spec) allow-think-bkl) => #t))

    (test-case "Phase-stratified cert relaxes ONLY Argmax tight-UMA think & snaps back"
      (let* ((sp   (current-epistemic-collapse-think-oopp-spec))
             (bklp (.@ sp think-bkl-min-cap-pct))
             (exp  (.@ sp think-exact-min-cap-pct))
             (fmin (.@ sp short-fpv-min-batch))
             (fmax (.@ sp short-fpv-max-batch))
             (fcap (.@ sp short-fpv-min-cap-pct))
             (fliv (.@ sp short-fpv-min-live-hot-pct))
             (fflr (.@ sp short-fpv-bkl-floor-q16)))
        ;; ZeroUlpExact NEVER relaxes
        (check (ect-phase-effective-cert-rank 2 #t #t 64 128 bklp exp) => 2)
        (check (ect-phase-effective-cert-rank 2 #f #t 64 128 bklp exp) => 2)
        ;; BoundedKl stays BoundedKl
        (check (ect-phase-effective-cert-rank 0 #t #t 64 128 bklp exp) => 0)
        (check (ect-phase-effective-cert-rank 0 #f #t 64 128 bklp exp) => 0)
        ;; Argmax tight-UMA (50% = 64/128) relaxes during think, snaps back in answer!
        (check (ect-phase-effective-cert-rank 1 #t #t 64 128 bklp exp) => 0)
        (check (ect-phase-effective-cert-rank 1 #f #t 64 128 bklp exp) => 1)
        ;; Wide UMA (>= 75%) or disabled allow-think-bkl stays Argmax
        (check (ect-phase-effective-cert-rank 1 #t #t 96 128 bklp exp) => 1)
        (check (ect-phase-effective-cert-rank 1 #t #f 64 128 bklp exp) => 1)
        ;; Short FPV Single-CB admission: live-hot + certificate floor strictly enforced
        (check (slab-short-fpv-single-cb-admissible? 8 4 1 39322 fflr 100 100 128 fmin fmax fcap fliv) => #t)
        ;; Strict Argmax/ZeroUlp rejected on FPV (`fpl > 0`)
        (check (slab-short-fpv-single-cb-admissible? 8 4 1 52429 fflr 100 100 128 fmin fmax fcap fliv) => #f)
        ;; Cold Hot-Core (`live-hot = 48 / 128 = 37.5% < 42%`) rejected for `B >= 2` to prevent miss storms!
        (check (slab-short-fpv-single-cb-admissible? 8 4 1 39322 fflr 48 100 128 fmin fmax fcap fliv) => #f)
        ;; Non-FPV multi-token speculative wave (`fpl = 0`) admitted when live-hot >= 75%
        (check (slab-short-fpv-single-cb-admissible? 8 0 1 52429 fflr 100 100 128 fmin fmax fcap fliv) => #t)
        (check (slab-short-fpv-single-cb-admissible? 17 4 1 39322 fflr 100 100 128 fmin fmax fcap fliv) => #f)
        ;; Ultra-sparse MoE (`cap/E < 40%`, e.g. 256-expert Qwen4-35B at 25%) clamps B1 BoundedKl up to Argmax (52429),
        ;; while 50%-residency MoE (`64/128`) keeps BoundedKl (39322)
        (check (expert-slab-b1-safe-floor-q16 'bounded-kl 39322 64 256) => 52429)
        (check (expert-slab-b1-safe-floor-q16 'bounded-kl 39322 58 256) => 52429)
        (check (expert-slab-b1-safe-floor-q16 'bounded-kl 39322 64 128) => 39322)
        (check (expert-slab-b1-safe-floor-q16 'zero-ulp-exact 65536 64 256) => 65536)
        ;; Cert coercion parity
        (check (ect-cert->rank BoundedKlCert.) => 0)
        (check (ect-cert->rank ArgmaxInvariantCert.) => 1)
        (check (ect-cert->rank ZeroUlpExactCert.) => 2)))

    (test-case "Non-slab query OOPP admission & hybrid GDN+MoE ticket bound"
      (let* ((sp  (current-epistemic-collapse-think-oopp-spec))
             (gqa (.@ sp query-oopp-min-gqa-tokens))
             (rec (.@ sp query-oopp-min-rec-tokens)))
        (check (ect-query-prefill-oopp-admissible? 0 #f 96 #f gqa rec) => #t)
        (check (ect-query-prefill-oopp-admissible? 1 #f 128 #t gqa rec) => #t)
        (check (ect-query-prefill-oopp-admissible? 1 #f 96 #t gqa rec) => #f)
        ;; Slab capture OR ZeroUlpExact ALWAYS fail closed
        (check (ect-query-prefill-oopp-admissible? 0 #t 256 #f gqa rec) => #f)
        (check (ect-query-prefill-oopp-admissible? 2 #f 256 #f gqa rec) => #f)
        (check (ect-oopp-gdn-moe-peak-tickets #t #t) => 3)
        (check (ect-oopp-gdn-moe-peak-tickets #f #t) => 1)))

    (test-case "Model-blind think delimiter extraction & convergence collapse FSM"
      ;; Qwen4-style template suffixes
      (check (ect-extract-close-think-tokens '(10 11 12 13) '(10 11 12 13 14 15)) => '(14 15))
      ;; Gemma4-style template suffixes
      (check (ect-extract-close-think-tokens '(100 101 102) '(100 101 102 103)) => '(103))
      ;; Identical suffixes -> empty (fail-closed)
      (check (ect-extract-close-think-tokens '(1 2 3) '(1 2 3)) => '())
      ;; `closeLen = 0` NEVER force-closes
      (check (ect-think-collapse-action #t #f #t #t 64 16 16 6 64 0) => +ect-think-action-continue+)
      ;; Premature grounded hit before `minFloor` NEVER force-closes
      (check (ect-think-collapse-action #t #f #t #t 4 4 16 6 64 2) => +ect-think-action-continue+)
      ;; Grounded hit at boundary after floor -> R1 force-close
      (check (ect-think-collapse-action #t #f #t #t 20 2 16 6 64 2) => +ect-think-action-force-close+)
      ;; Hard budget cap -> R1 force-close
      (check (ect-think-collapse-action #t #f #f #f 64 0 16 6 64 2) => +ect-think-action-force-close+)
      ;; Absorbing after close
      (check (ect-think-collapse-action #t #t #t #t 20 6 16 6 64 2) => +ect-think-action-answer+))

    (test-case "Delta drafter seeding & boilerplate :PROPERTIES: overlay suppression"
      (check (ect-drafter-delta-seed-admissible? #t #t 400 24) => #t)
      ;; Cut change forces full rebuild
      (check (ect-drafter-delta-seed-admissible? #f #t 400 24) => #f)
      (check (ect-drafter-delta-seed-admissible? #t #f 400 24) => #f)
      ;; Pure :PROPERTIES: suppression vs matched/substantive preservation
      (check (ect-detail-overlay-suppressible? 0 0 #f) => #t)
      (check (ect-detail-overlay-suppressible? 0 1 #f) => #f)
      (check (ect-detail-overlay-suppressible? 0 0 #t) => #f)
      (check (ect-detail-overlay-suppressible? 1 0 #f) => #f)
      ;; End-to-end `hf-project-causal-cut-sections` skips pure :PROPERTIES: focal overlay on ancestor drill-down
      (let* ((anc6-txt "* Ancestor 6 Archive\nBaseline archive overview.\n")
             (anc7-txt "* Ancestor 7 Telemetry\nThermal conduit baseline.\n:PROPERTIES:\n:VALVE_ID: ORION-7721-VALVE\n:END:\n")
             (foc-txt  "* Focal Reactor Spec\nPrimary coolant specification is 418.7 K.\n:PROPERTIES:\n:ID: sec-focal-reactor\n:AUTHORITY: 2\n:END:\n")
             (n0 (make-epistemic-org-node "sec-anc-6" #f "sec-anc-6" 1 1 "Ancestor 6 Archive"
                   '("archive") '() '() '() '() #t +EPISTEMIC-MODE-COMMITTED+ 0 1 100 10 2 "default" 50 50 50 '()))
             (n1 (make-epistemic-org-node "sec-anc-7" "sec-anc-6" "sec-anc-6" 2 1 "Ancestor 7 Telemetry"
                   '("telemetry") '() '() '() '() #t +EPISTEMIC-MODE-COMMITTED+ 0 1 100 10 2 "default" 90 90 90 '()))
             (n2 (make-epistemic-org-node "sec-focal-reactor" "sec-anc-7" "sec-anc-6" 3 1 "Focal Reactor Spec"
                   '("reactor") '() '() '() '() #t +EPISTEMIC-MODE-COMMITTED+ 0 1 100 10 2 "default" 110 110 110 '()))
             (gr (make-epistemic-org-graph (list n0 n1 n2) '() '()))
             (ix (epistemic-build-org-graph-index gr))
             (ctx (make-epistemic-mvcc-query-ctx 10 10 0 "default" 4))
             (raw-ht (make-hash-table))
             (fht (make-hash-table)))
        (hash-put! raw-ht "sec-anc-6" anc6-txt)
        (hash-put! raw-ht "sec-anc-7" anc7-txt)
        (hash-put! raw-ht "sec-focal-reactor" foc-txt)
        (let ((cplan (epistemic-resolve-causal-cut
                       ix ctx '(id "sec-focal-reactor") max-hops: 4
                       materialize-fn: (lambda (uid _nd) (cons uid (hash-ref raw-ht uid ""))))))
          (check (epistemic-causal-cut-plan-admitted? cplan) => #t)
          (let-values (((sec-data _pht _sb _an _l1 _l2 _l3 _rb)
                        (hf-project-causal-cut-sections
                          cplan fht raw-ht '(id "sec-focal-reactor")
                          "What is the VALVE_ID ORION-7721-VALVE in Ancestor 7?" #t 2048)))
            (let ((sids (map (lambda (v) (vector-ref v 0)) sec-data)))
              (check (and (member "sec-anc-7#detail" sids) #t) => #t)
              (check (and (member "sec-focal-reactor#detail" sids) #t) => #f))))))

    (test-case "Headroom-safe pre-mount fill cap locks zero oversubscription"
      (let* ((sp   (current-epistemic-collapse-think-oopp-spec))
             (flr  (.@ sp premount-headroom-floor-mib))
             (sdiv (.@ sp premount-slack-divisor))
             (trb  (* (.@ sp premount-tight-round-mib) 1048576))
             (tcap (.@ sp premount-tight-max-cap)))
        ;; Pressure > 0 or swapout > 0 -> 0
        (check (slab-headroom-safe-fill-cap 8192 flr 1 0 40 3145728 10 sdiv trb tcap) => 0)
        (check (slab-headroom-safe-fill-cap 8192 flr 0 5 40 3145728 10 sdiv trb tcap) => 0)
        (check (slab-headroom-safe-fill-cap flr flr 0 0 40 3145728 10 sdiv trb tcap) => 0)
        ;; Tight 35B MoE (40 layers * 4.5 MiB = 180 MiB/round > 128 MiB) caps cleanly <= 4 & <= slack/4
        (let* ((nl 40) (sb 4718592)
               (cap (slab-headroom-safe-fill-cap 8192 flr 0 0 nl sb 10 sdiv trb tcap)))
          (check (and (> cap 0) (<= cap 4)) => #t)
          (check (<= (* cap nl sb) (* (quotient (- 8192 flr) sdiv) 1048576)) => #t))
        ;; Pure Tier-1 slab algebra, Epistemic Think/OOPP feature policy & controller POO prototypes
        (check ((.@ EpistemicThinkOoppPolicy. phase-effective-cert-rank) 1 #t #t 64 128 40 75) => 0)
        (check ((.@ SlabResidencySingleCbAlgebra. mode-b-adaptive-span) 3 5 30 2 5 10) => 10)
        (check ((.@ EpistemicThinkCollapseController. extract-close-tokens) '(1 2) '(1 2 3)) => '(3))))

    (test-case "Top-1-protected B=1 pruning, low-residency KV sanctity, FPV compaction & Mode-B ROI"
      ;; 1. Low-residency 256-expert context-mount union compaction MUST fail closed
      (check (ect-moe-prefill-union-compact-ok? #t 373 39322 64 64 256) => #f)
      ;; 50%-residency warm Gemma-4 (64/128, live=56) admits union compaction cleanly
      (check (ect-moe-prefill-union-compact-ok? #t 373 39322 64 56 128) => #t)
      ;; 2. Top-1-protected B=1 pruning NEVER drops cold Top-1 on 256-expert 25%-residency MoE
      ;;    even when remaining resident experts sum to >= 65% of routing mass!
      (let* ((e2s (make-s32vector 256 -1)))
        (s32vector-set! e2s 10 0) (s32vector-set! e2s 11 1)
        (s32vector-set! e2s 12 2) (s32vector-set! e2s 13 3)
        (let-values (((ke kw _zw cd ren?)
                      (ect-moe-b1-prune-row
                        'bounded-kl 39322 64 256 8
                        '(99 10 11 12 13 200 201 202)
                        '(0.30 0.20 0.18 0.16 0.12 0.02 0.01 0.01)
                        e2s)))
          (check (and (memv 99 ke) #t) => #t)
          (check (> cd 0) => #t)
          (check ren? => #t)
          ;; Exact L1 mass sum preserved (`1.00`)
          (let ((s (apply + kw)))
            (check (< (abs (- s 1.0)) 1e-5) => #t))))
      ;; 3. Scale-invariant FPV query-prefix compaction admits 64/128 & 64/256, protects spine & Top-1
      (check (ect-moe-fpv-compact-eligible? #t 16076 29 64 128 40 28) => #t)
      (check (ect-moe-fpv-compact-eligible? #t 16076 29 64 256 48 28) => #t)
      ;; ZeroUlpExact (`alpha = 0`) is strictly immutable
      (check (ect-moe-fpv-compact-eligible? #t 0 29 64 128 40 28) => #f)
      ;; Verify spine rows `sp-row - 1` and `sp-row` untouched + non-spine Top-1 preserved
      (let* ((pool (create-pre-wired-pool-state 1 128 8 slice-bytes: 1048576 dense-and-kv-mib: 100
                     um2a-wired-budget-mib: 4096 cap-per-layer: 64 policy: PreWiredExpertSlabPoolPolicy.))
             (e2s  (vector-ref (pre-wired-pool-state-e2s-vec pool) 0))
             (B 6) (K 4) (E 128)
             (ids (make-u32vector (* B K) 0))
             (ws  (make-f32vector (* B K) 0.0)))
        (s32vector-set! e2s 1 0) (s32vector-set! e2s 2 1)
        (do ((b 0 (+ b 1))) ((>= b B))
          (let ((base (* b K)))
            ;; Row b: cold Top-1 = 50+b (w=0.40), resident 1 (0.30), resident 2 (0.20), cold tail 90+b (0.10)
            (u32vector-set! ids (+ base 0) (+ 50 b)) (f32vector-set! ws (+ base 0) 0.40)
            (u32vector-set! ids (+ base 1) 1)        (f32vector-set! ws (+ base 1) 0.30)
            (u32vector-set! ids (+ base 2) 2)        (f32vector-set! ws (+ base 2) 0.20)
            (u32vector-set! ids (+ base 3) (+ 90 b)) (f32vector-set! ws (+ base 3) 0.10)))
        (let-values (((_zw cd rp re ren? _pfp)
                      (ect-moe-fpv-prefix-compact! pool 0 B K E ids ws 40 5)))
          ;; Spine rows 4 & 5 remain 100% exact (`ids[4*4+3]=94`, `ids[5*4+3]=95`)
          (check (u32vector-ref ids (+ (* 4 K) 3)) => 94)
          (check (u32vector-ref ids (+ (* 5 K) 3)) => 95)
          ;; Non-spine row 0 retains its cold Top-1 `50` and drops cold tail `90` (`cd > 0`, `ren? = #t`)
          (check (u32vector-ref ids 0) => 50)
          (check (> cd 0) => #t)
          (check ren? => #t)))
      ;; 4. Live-hot B=1 Mode-B gate & net-sync-savings ROI + Large-GGUF reserve + ExtremeSpeedMoeMixin
      (check (ect-moe-b1-single-cb-live-hot-ok? 1 30 64 128 45430) => #f)
      (check (ect-moe-b1-single-cb-live-hot-ok? 1 36 64 128 45430) => #t)
      (check (ect-moe-b1-single-cb-live-hot-ok? 1 56 64 128 45430) => #t)
      (let-values (((nr ncd) (ect-moe-mode-b-token-roi-step 4 30 6 4 0)))
        (check nr => 5) (check ncd => 0))
      (let-values (((nr ncd) (ect-moe-mode-b-token-roi-step 2 30 0 6 20)))
        (check nr => 0) (check ncd => 4))
      (check (> (ect-moe-large-model-reserve-mib 40 256 2097152 32768) 0) => #t)
      (check (ect-moe-large-model-reserve-mib 40 256 2097152 32768 12288) => 3584)
      (check (ect-moe-large-model-reserve-mib 30 128 1179648 32768 1800) => 0)
      ;; 5. ROI-adaptive Mode-B superblock span, Mode-A B=1 resume, and over-RAM cold eviction
      (check (ect-moe-mode-b-adaptive-span 64 128 0 30) => 3)
      (check (ect-moe-mode-b-adaptive-span 64 128 2 30) => 6)
      (check (ect-moe-mode-b-adaptive-span 64 128 5 30) => 10)
      (check (slab-mode-a-b1-checkpointed-resume-admissible? 1 14 30) => #t)
      (check (slab-mode-a-b1-checkpointed-resume-admissible? 4 14 30) => #f)
      (check (slab-over-ram-cold-evict-admissible? (* 14 1073741824) 32768 55) => #f)
      (check (slab-over-ram-cold-evict-admissible? (* 34 1073741824) 32768 55) => #t)
      ;; 6. Empty Base-Core slot reclamation, over-RAM cap clamp, full premount target, & chunk pre-advise
      (check (slab-empty-slot-reclaim-safe? 5 24 81 #t #f) => #f)
      (check (slab-empty-slot-reclaim-safe? 5 24 81 #f #t) => #f)
      (check (slab-empty-slot-reclaim-safe? 5 24 81 #f #f) => #t)
      (let* ((pool (create-pre-wired-pool-state 1 32 4 slice-bytes: 1048576 dense-and-kv-mib: 64
                     um2a-wired-budget-mib: 1024 cap-per-layer: 6 policy: PreWiredExpertSlabPoolPolicy.))
             (slots (vector-ref (pre-wired-pool-state-layers-vec pool) 0)))
        ;; Base-Core `[0..2]`: occupy slot 0, leave 1 & 2 empty; Dynamic `[3..5]`: occupy 3 & 4, leave 5 empty.
        (set! (pre-wired-pool-slot-expert-id (vector-ref slots 0)) 10)
        (set! (pre-wired-pool-slot-expert-id (vector-ref slots 3)) 13)
        (set! (pre-wired-pool-slot-expert-id (vector-ref slots 4)) 14)
        ;; Dynamic slot 5 is preferred before vacant Base-Core slot 1!
        (check (expert-find-free-t1-slot slots 3 6 '()) => 5)
        ;; Once dynamic `[3..5]` is full, vacant Base-Core slot 1 is reclaimed while occupied slot 0 stays untouched!
        (set! (pre-wired-pool-slot-expert-id (vector-ref slots 5)) 15)
        (check (expert-find-free-t1-slot slots 3 6 '()) => 1)
        (check (pre-wired-pool-slot-expert-id (vector-ref slots 0)) => 10))
      ;; Near-RAM (21.5 GiB / 32 GiB = 67%): bounded by near-ram-max-cap-pct (72% = 184), Deep Over-RAM (>=95%): 50% = 128
      (check (ect-moe-over-ram-cap-clamp 107 256 8 40 2097152 32768 1500) => 107)
      (check (ect-moe-over-ram-cap-clamp 220 256 8 40 2097152 32768 1500) => 184)
      (check (ect-moe-over-ram-cap-clamp 220 256 8 40 3400000 32768 1500) => 128)
      (check (ect-moe-over-ram-cap-clamp 84 128 8 30 3500000 32768 1800) => 84)
      (check (slab-premount-target-fill-cap 12 56 6 84 (* 15 1073741824) 32768 55) => 56)
      (check (slab-premount-target-fill-cap 12 56 6 64 (* 22 1073741824) 32768 55) => 6)
      (check (ect-moe-stage-chunk-preadvise? 1 32) => #f)
      (check (ect-moe-stage-chunk-preadvise? 8 32) => #t)
      (check (ect-moe-stage-chunk-preadvise? 33 32) => #f)
      (check (ect-moe-active-wave-free-fill-ok? #f 46 74 0) => #t)
      (check (ect-moe-active-wave-free-fill-ok? #f 46 74 4) => #f)
      (check (ect-moe-active-wave-free-fill-ok? #f 74 74 0) => #f)
      (check (ect-moe-active-wave-free-fill-ok? #t 46 74 0) => #f)
      ;; 7. Domain Hot-Reload & Anti-Thrash Closure (`DHT-1..5`)
      (check (ect-moe-rebalance-cooldown-ok? 600 0 512 1 0 0) => #t)
      (check (ect-moe-rebalance-cooldown-ok? 2048 600 512 3 1 1) => #f)
      (check (ect-moe-rebalance-cooldown-ok? 1000 600 512 6 1 1) => #f)
      (check (ect-moe-rebalance-cooldown-ok? 1200 600 512 5 1 1) => #t)
      (check (ect-moe-default-refine-ok? 2 0 2 2 0) => #t)
      (check (ect-moe-default-refine-ok? 2 2 2 3 2) => #f)
      (check (ect-moe-default-refine-ok? 3 2 2 3 2) => #t)
      (check (ect-moe-premount-ascent-reclaim-ok? 111 111 0 8 0 #t #t) => #f)
      (check (ect-moe-premount-ascent-reclaim-ok? 111 222 1 8 0 #t #t) => #f)
      (check (ect-moe-premount-ascent-reclaim-ok? 111 222 0 8 20 #f #t) => #t)
      (check (ect-moe-premount-ascent-reclaim-ok? 111 222 0 8 2 #f #f) => #t)
      (check (ect-moe-premount-ascent-reclaim-ok? 111 222 0 8 20 #f #f) => #f)
      (check (slab-inram-aware-premount-fill-cap 8500 1536 4096 1 0 30 3774873 56 1 4 134217728 4 (* 15 1000000000) 32768 55) => 0)
      (check (slab-inram-aware-premount-fill-cap 8500 1536 4096 0 0 30 3774873 56 1 4 134217728 4 (* 15 1000000000) 32768 55) => 56)
      (check (slab-inram-aware-premount-fill-cap 8500 1536 4096 0 0 40 3774873 6 1 4 134217728 4 (* 25 1000000000) 32768 55) => 4)
      (check (ect-moe-rebalance-single-cb-floor-cap 63 128 14) => 36)
      (check (ect-moe-rebalance-single-cb-floor-cap 35 128 14) => 14)
      ;; 8. Single-Authority Zero-Drift Hot-Reload Closure (`DHT-6..8`)
      (check (ect-moe-demand-backed-premount-reclaim-cap 8 6 2 0) => 0)
      (check (ect-moe-demand-backed-premount-reclaim-cap 8 0 0 0) => 0)
      (check (ect-moe-demand-backed-premount-reclaim-cap 8 2 5 0) => 3)
      (check (ect-moe-demand-backed-premount-reclaim-cap 8 6 0 4) => 4)
      (check (slab-reconcile-sync-bind-cap 24 4 2 #f) => 4)
      (check (slab-reconcile-sync-bind-cap 24 4 2 #t) => 2)
      (check (slab-reconcile-sync-bind-cap 1 4 2 #t) => 1)
      (check (ect-moe-lineage-mutate-admissible? #t) => #f)
      (check (ect-moe-lineage-mutate-admissible? #f) => #t)
      (check (slab-slot-owner-sync-keep? #t #t #t) => #t)
      (check (slab-slot-owner-sync-keep? #t #f #t) => #f)
      (check (slab-slot-owner-sync-keep? #f #t #t) => #f)
      ;; 9. Bind-Matched Advise & Idempotent Same-Cut Reconcile Fast-Path (`DHT-9..10`)
      (check (slab-reconcile-bind-matched-advise-cap 0 #f 2 0) => 0)
      (check (slab-reconcile-bind-matched-advise-cap 4 #f 2 0) => 2)
      (check (slab-reconcile-bind-matched-advise-cap 1 #f 2 0) => 1)
      (check (slab-reconcile-bind-matched-advise-cap 2 #t 2 0) => 0)
      (check (slab-scheduled-prewarm-advise-cap 4 #f 0) => 4)
      (check (slab-scheduled-prewarm-advise-cap 4 #t 0) => 0)
      (check (ect-moe-reconcile-fast-skip-ok? #t #f #t #t 0) => #t)
      (check (ect-moe-reconcile-fast-skip-ok? #t #t #t #t 0) => #f)
      (check (ect-moe-reconcile-fast-skip-ok? #t #f #t #t 2) => #f)
      (check (ect-moe-reconcile-fast-skip-ok? #f #f #t #t 0) => #f)
      (check (ect-moe-reconcile-fast-skip-ok? #t #f #f #t 0) => #f)
      ;; 10. Shannon Adaptive `K`-Collapse & MoE `B > 1` Cold-Probe Cap (`DHT-11..12`)
      (check (ect-moe-shannon-k-min 8 39322) => 2)
      (check (ect-moe-shannon-k-min 8 52429) => 4)
      (check (slab-shannon-bkl-k-min 8 39322 0) => 1)
      (check (ect-moe-cold-probe-batch-cap #t) => 8)
      (check (ect-moe-cold-probe-batch-cap #f) => 4)
      (check (slab-moe-cold-probe-batch-cap #t 32) => 8)
      ;; 11. Full-Envelope Prefill Active Fill & B>=1 Handoff Closure (`DHT-13`)
      (check (ect-moe-prefill-active-free-fill-ok? #t 4 24 86 0) => #t)
      (check (ect-moe-prefill-active-free-fill-ok? #t 4 82 86 0) => #f)
      (check (ect-moe-prefill-active-free-fill-ok? #t 1 24 86 0) => #f)
      (check (ect-moe-prefill-handoff-free-fill-cap 24 86) => 48)
      (check (ect-moe-prefill-handoff-free-fill-cap 82 86) => 0)
      ;; 12. In-RAM Shared-Chunk Full-Slab & Over-RAM Handoff/Split-Ind Guards (`DHT-14..15`)
      (check (slab-inram-shared-chunk-admissible? 16000000000 32768 62 1 0) => #t)
      (check (slab-inram-shared-chunk-admissible? 34000000000 32768 62 0 0) => #f)
      (check (slab-inram-shared-chunk-admissible? 16000000000 32768 62 2 0) => #f)
      (check (slab-inram-shared-chunk-admissible? 16000000000 32768 62 0 1) => #f)
      (check (ect-moe-prefill-handoff-free-fill-cap 10 58 #t) => 16)
      (check (ect-moe-prefill-handoff-free-fill-cap 10 128 #f) => 48)
      (check (ect-moe-split-ind-max-layer-misses 40 13) => 13)
      (check (ect-moe-split-ind-max-layer-misses 40 2) => 10)
      (check (ect-moe-prefill-active-free-fill-ok? #t 4 10 58 0 #t) => #t)
      (check (ect-moe-prefill-active-free-fill-ok? #t 4 10 58 16 #t) => #f)
      (check (ect-moe-prefill-active-free-fill-ok? #t 4 10 128 2 #f) => #t)
      (with-epistemic-collapse-think-oopp-spec ExtremeSpeedMoeMixin.
        (lambda ()
          (let ((sp (current-epistemic-collapse-think-oopp-spec)))
            (check (.@ sp fpv-cold-union-cap) => 12)
            (check (.@ sp quiescent-free-fill-max-per-layer) => 48)
            (check (ect-moe-mode-b-adaptive-span 64 128 1 30) => 6)
            (check (ect-moe-mode-b-adaptive-span 64 128 3 30) => 10)))))

    (test-case "Three-Domain POO Policy Contract Decomposition & Exact Bijection"
      ;; Each domain sub-spec validates independently and carries its exact default values.
      (check (eq? (validate-residency-slab-policy-spec! ResidencySlabPolicySpec.) ResidencySlabPolicySpec.) => #t)
      (check (eq? (validate-think-oopp-policy-spec! ThinkOoppPolicySpec.) ThinkOoppPolicySpec.) => #t)
      (check (eq? (validate-dflash-draft-policy-spec! DFlashDraftPolicySpec.) DFlashDraftPolicySpec.) => #t)
      (check (.@ ResidencySlabPolicySpec. premount-headroom-floor-mib) => 4096)
      (check (.@ ResidencySlabPolicySpec. near-ram-max-cap-pct) => 72)
      (check (.@ ThinkOoppPolicySpec. policy-id) => 'epistemic-collapse-think-oopp)
      (check (.@ ThinkOoppPolicySpec. bkl-shannon-k-min) => 2)
      (check (.@ DFlashDraftPolicySpec. dflash-frspec-k) => 88064)
      (check (.@ DFlashDraftPolicySpec. dflash-draft-frspec-k) => 65536)
      (check (.@ DFlashDraftPolicySpec. dflash-max-ram-mib) => 512)
      ;; Disjoint partition: Residency (43) + ThinkOopp (15) + DFlash (10) == 68 composed slots.
      (let* ((s1 (.all-slots (.ref ResidencySlabPolicyContract 'effective-slots)))
             (s2 (.all-slots (.ref ThinkOoppPolicyContract 'effective-slots)))
             (s3 (.all-slots (.ref DFlashDraftPolicyContract 'effective-slots)))
             (sc (.all-slots (.ref EpistemicCollapseThinkOoppContract 'effective-slots))))
        (check (length s1) => 43)
        (check (length s2) => 15)
        (check (length s3) => 10)
        (check (length sc) => 68)
        (check (not (ormap (lambda (k) (memq k s2)) s1)) => #t)
        (check (not (ormap (lambda (k) (memq k s3)) s1)) => #t)
        (check (not (ormap (lambda (k) (memq k s3)) s2)) => #t)
        ;; Every composed slot matches its originating domain sub-spec identically.
        (for-each (lambda (k) (check (equal? (.ref EpistemicCollapseThinkOoppSpec. k) (.ref ResidencySlabPolicySpec. k)) => #t)) s1)
        (for-each (lambda (k) (check (equal? (.ref EpistemicCollapseThinkOoppSpec. k) (.ref ThinkOoppPolicySpec. k)) => #t)) s2)
        (for-each (lambda (k) (check (equal? (.ref EpistemicCollapseThinkOoppSpec. k) (.ref DFlashDraftPolicySpec. k)) => #t)) s3))
      ;; Fail-closed standalone domain validators reject out-of-bounds overrides.
      (check-exception
        (validate-dflash-draft-policy-spec!
          (proto-compose (.o dflash-block-size: 12) DFlashDraftPolicySpec.))
        true)
      (check-exception
        (validate-think-oopp-policy-spec!
          (proto-compose (.o think-min-floor-tokens: 999) ThinkOoppPolicySpec.))
        true)
      (check-exception
        (validate-residency-slab-policy-spec!
          (proto-compose (.o split-ind-max-layer-misses: 99) ResidencySlabPolicySpec.))
        true))

    (test-case "Think-OOPP live stream guard blocks soft-budget force-close inside open code fence"
      (let* ((probe-fn (lambda (th?) (if th? '(1 2 3) '(1 2 3 99))))
             (dec-fn   (lambda (ts) (if (and (pair? ts) (= (car ts) 99)) "</think>" "x")))
             (g        (ect-stream-create-guard #f #t 1 probe-fn dec-fn max-think-budget-opt: #f)))
        ;; Advance to soft-budget=512 inside an open code fence (` ```python\n `).
        (ect-stream-observe-token! g 10 "``")
        (ect-stream-observe-token! g 11 "`python\n")
        (do ((i 0 (+ i 1))) ((>= i 512))
          (ect-stream-observe-token! g 12 "def inc(self):\n"))
        ;; Newlines inside an open code fence must NOT trigger soft-budget force-close.
        (check (ect-stream-force-close-ready? g) => #f)
        ;; Closing the fence and ending the clause unlocks clean force-close.
        (ect-stream-observe-token! g 13 "```\n")
        (check (ect-stream-force-close-ready? g) => #t)))))
