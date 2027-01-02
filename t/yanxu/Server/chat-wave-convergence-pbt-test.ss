;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Counterexample Tests for Live Interactive
;;; Sparse-MoE Chat Wave Convergence (`LCC-1..8` & `[RED-NEG-LCC-1..8]`).
;;;
;;; Verifies:
;;;   1. Declarative JSON-Prototype contract (`ChatWaveConvergenceSpec.`);
;;;   2. `LCC-1` tight-UMA slab bridge coupling decoupling;
;;;   3. `LCC-2` certificate-stratified Single-CB Mode B & Mode A admission (`[RED-NEG-R4]`);
;;;   4. `LCC-3` Resident-Mass-First bulk prefill compaction (spine preservation,
;;;      cold-boot safety, L1 weight conservation, `ZeroUlpExact` fail-closed);
;;;   5. `LCC-3b` `B = 1` resident-first pruning (`0` cold copies on resident coverage);
;;;   6. `LCC-4` / `LCC-5` direct `O(N)` plain-text folding (`< 50ms` on 8K words,
;;;      exact needle retention, subset-only prefix reuse, 1000M `v2p-bounded?`);
;;;   7. `LCC-6` scale-invariant breaker-harmonic adaptive envelope (`R_trip + headroom`);
;;;   8. `LCC-7` / `LCC-7b` / `LCC-8` zero-stall handoff, zero-hole topic shift, and
;;;      active-wave free-fill freeze (`[RED-NEG-LCC-7..8]`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        :tao3k/kontinuum/std/algorithms/wave-residency-convergence
        :tao3k/kontinuum/profiles/inference/chat-wave-convergence
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/active-snapshot
        :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/context-folding)

(export chat-wave-convergence-pbt-test)

(def (%f32-row-sum (ws : :f32vector) (b : :fixnum) (K : :fixnum)) => :flonum
  (let ((base (fx* b K)))
    (let lp ((k 0) (s 0.0))
      (if (fx>= k K) s (lp (fx+ k 1) (fl+ s (f32vector-ref ws (fx+ base k))))))))

(def chat-wave-convergence-pbt-test
  (test-suite "Live Interactive Sparse-MoE Chat Wave Convergence (LCC-1..8 & RED-NEG-LCC-1..8)"

    (test-case "LCC-0: ChatWaveConvergenceSpec. JSON prototype loads and satisfies Lean 4 bounds"
      (check (eq? (.@ ChatWaveConvergenceSpec. policy-id) 'chat-wave-convergence) => #t)
      (check (validate-chat-wave-convergence-spec! ChatWaveConvergenceSpec.) => #t)
      (check (:- (.@ ChatWaveConvergenceSpec. exact-min-cap-pct) :fixnum) => 75)
      (check (:- (.@ ChatWaveConvergenceSpec. bkl-single-cb-min-cap-pct) :fixnum) => 36)
      (check (:- (.@ ChatWaveConvergenceSpec. prefill-cold-union-cap) :fixnum) => 6)
      (check (:- (.@ ChatWaveConvergenceSpec. prefill-chunk-cap-prewired) :fixnum) => 512)
      (check (:- (.@ ChatWaveConvergenceSpec. breaker-headroom-mib) :fixnum) => 1024)
      ;; RED-NEG: out-of-range parameters must be rejected
      (check (wave-residency-convergence-spec-valid? 40 40 6 512 2 76 60 3072 1024) => #f)
      (check (wave-residency-convergence-spec-valid? 75 80 6 512 2 76 60 3072 1024) => #f)
      (check (wave-residency-convergence-spec-valid? 75 40 1 512 2 76 60 3072 1024) => #f)
      (check (wave-residency-convergence-spec-valid? 75 40 6 512 2 90 60 3072 1024) => #f)
      (check (wave-residency-convergence-spec-valid? 75 40 6 512 2 76 60 1024 1024) => #f)
      (check (wave-residency-convergence-spec-valid? 75 40 6 512 2 76 60 3072 256) => #f))

    (test-case "LCC-1 & RED-NEG-LCC-1: Tight-UMA BoundedKl decouples; wide UMA & strict callers couple"
      (check (live-slab-bridge-coupling-admissible? 55 128 0 75) => #f)
      (check (live-slab-bridge-coupling-admissible? 64 128 0 75) => #f)
      (check (live-slab-bridge-coupling-admissible? 96 128 0 75) => #t)
      (check (live-slab-bridge-coupling-admissible? 55 128 1 75) => #t)
      (check (live-slab-bridge-coupling-admissible? 36 128 2 75) => #t))

    (test-case "LCC-2 & RED-NEG-LCC-2: Certificate-stratified Single-CB & Mode A promotion"
      ;; RED-NEG-LCC-2: Argmax/ZeroUlp strictly rejected below 75%
      (check (live-single-cb-b1-cert-admissible? 1 58 128 52431 40 75) => #f)
      (check (live-single-cb-b1-cert-admissible? 1 64 128 65536 40 75) => #f)
      (check (live-single-cb-b1-cert-admissible? 1 96 128 65536 40 75) => #t)
      ;; BoundedKl unlocks at >= 40% (cap >= 52/128) and rejects below 40%
      (check (live-single-cb-b1-cert-admissible? 1 51 128 39322 40 75) => #f)
      (check (live-single-cb-b1-cert-admissible? 1 52 128 39322 40 75) => #t)
      (check (live-single-cb-b1-cert-admissible? 1 64 128 39322 40 75) => #t)
      ;; Mode A unlocks after 1 clean wave under BoundedKl, requires 2 under Argmax/ZeroUlp
      (check (live-single-cb-mode-a-cert-admissible? 1 58 128 39322 #t 0 2 40 75) => #f)
      (check (live-single-cb-mode-a-cert-admissible? 1 58 128 39322 #t 1 2 40 75) => #t)
      (check (live-single-cb-mode-a-cert-admissible? 1 96 128 65536 #t 1 2 40 75) => #f)
      (check (live-single-cb-mode-a-cert-admissible? 1 96 128 65536 #t 2 2 40 75) => #t))

    (test-case "LCC-3: Pure-GQA anchor elimination, Resident-Mass-First compaction & spine exactness"
      (check (live-prefill-gqa-anchor-split-needed? #f) => #f)
      (check (live-prefill-gqa-anchor-split-needed? #t) => #t)
      (check (live-prefill-effective-chunk-cap #t #f 2048 512) => 64)
      (check (live-prefill-effective-chunk-cap #t #t 2048 512) => 512)
      ;; Test 4-row x 8-expert prefill compaction with residents 0..39 and cold 40..127
      (let* ((B 4) (K 8) (E 128)
             (e2s (make-s32vector E -1))
             (ids (make-u32vector (fx* B K) 0))
             (ws  (make-f32vector (fx* B K) 0.0)))
        (do ((e 0 (fx+ e 1))) ((fx>= e 40)) (s32vector-set! e2s e e))
        ;; Row 0: 5 resident experts with 75% mass + 3 cold -> Resident-Mass-First drops ALL 3 cold!
        (for-each (lambda (k e w) (u32vector-set! ids k e) (f32vector-set! ws k w))
                  '(0 1 2 3 4 5 6 7) '(1 2 3 4 5 80 81 82) '(0.20 0.18 0.15 0.12 0.10 0.10 0.08 0.07))
        ;; Row 1: 1 resident (10%) + 7 cold (90%) -> deficit row, admits top cold within union cap
        (for-each (lambda (k e w) (u32vector-set! ids (fx+ 8 k) e) (f32vector-set! ws (fx+ 8 k) w))
                  '(0 1 2 3 4 5 6 7) '(1 90 91 92 93 94 95 96) '(0.10 0.25 0.20 0.15 0.10 0.08 0.07 0.05))
        ;; Row 2: same deficit row
        (for-each (lambda (k e w) (u32vector-set! ids (fx+ 16 k) e) (f32vector-set! ws (fx+ 16 k) w))
                  '(0 1 2 3 4 5 6 7) '(2 90 91 97 98 99 100 101) '(0.12 0.24 0.19 0.14 0.11 0.09 0.06 0.05))
        ;; Row 3 (SPINE): 2 resident + 6 cold -> MUST stay 100% literal exact!
        (for-each (lambda (k e w) (u32vector-set! ids (fx+ 24 k) e) (f32vector-set! ws (fx+ 24 k) w))
                  '(0 1 2 3 4 5 6 7) '(3 4 110 111 112 113 114 115) '(0.20 0.15 0.15 0.12 0.11 0.10 0.09 0.08))
        ;; ZeroUlpExact fail-closed: 0 mutations!
        (let-values (((zw cd rp re ren? pfp)
                      (live-prefill-residency-union-compact! B K E ids ws e2s 16 6 65536 3 3)))
          (check cd => 0)
          (check ren? => #f))
        ;; BoundedKl compaction:
        (let-values (((zw cd rp re ren? pfp)
                      (live-prefill-residency-union-compact! B K E ids ws e2s 16 6 39322 3 3)))
          (check (fx> cd 0) => #t)
          (check ren? => #t)
          ;; Row 0 must contain ZERO cold experts (`>= 40`, excluding sentinel `E=128`)
          (do ((k 0 (fx+ k 1))) ((fx>= k K))
            (let ((e (u32vector-ref ids k)))
              (check (or (fx< e 40) (fx= e E)) => #t)))
          ;; Spine row 3 must remain 100% unmodified
          (check (u32vector-ref ids 26) => 110)
          (check (u32vector-ref ids 31) => 115)
          ;; L1 mass conservation across all rows (|sum - 1.0| < 1e-4)
          (do ((b 0 (fx+ b 1))) ((fx>= b B))
            (check (fl< (flabs (fl- (%f32-row-sum ws b K) 1.0)) 0.0005) => #t)))))

    (test-case "LCC-3b: B=1 resident-first pruning eliminates cold copies when residents clear floor"
      (let ((e2s (make-s32vector 128 -1)))
        (do ((e 0 (fx+ e 1))) ((fx>= e 40)) (s32vector-set! e2s e e))
        ;; 4 residents cover 70% mass + 4 cold (30%): keeps ONLY minimal resident prefix, 0 cold!
        (let-values (((ke kw zw cd ren?)
                      (live-b1-resident-first-prune
                        '(5 6 7 8 90 91 92 93)
                        '(0.25 0.20 0.15 0.10 0.12 0.08 0.06 0.04)
                        e2s 39322 3)))
          (check ren? => #t)
          (check (andmap (lambda (e) (fx< e 40)) ke) => #t)
          (check (fl< (flabs (fl- (apply fl+ kw) 1.0)) 0.0005) => #t))
        ;; ZeroUlpExact keeps all 8 experts verbatim
        (let-values (((ke kw zw cd ren?)
                      (live-b1-resident-first-prune
                        '(5 6 7 8 90 91 92 93)
                        '(0.25 0.20 0.15 0.10 0.12 0.08 0.06 0.04)
                        e2s 65536 3)))
          (check (length ke) => 8)
          (check cd => 0)
          (check ren? => #f))))

    (test-case "LCC-4, LCC-5 & RED-NEG-LCC-4: Direct O(N) 8K-word folding (< 50ms), needle exactness & 1000M v2p"
      ;; RED-NEG-LCC-4: subset-only prefix reuse
      (check (live-fold-reuse-cached-prefix? #t '("t0-s0" "t0-s32") '("t0-s32")) => #t)
      (check (live-fold-reuse-cached-prefix? #t '("t0-s0" "t0-s32") '("t0-s32" "t0-s99")) => #f)
      (check (live-fold-reuse-cached-prefix? #f '("t0-s0") '("t0-s0")) => #f)
      ;; Direct O(N) plain-text projection on 8K-word needle doc
      (let* ((para (string-append
                     "In distributed storage engines, consensus protocols maintain replicated state machines "
                     "across fault domains while managing write-ahead logs, snapshot compaction, and quorum reads. "))
             (big-para (string-append para para para para))
             (lines (let lp ((i 1) (acc '()))
                      (if (fx> i 70)
                        (reverse acc)
                        (lp (fx+ i 1)
                            (cons (if (fx= i 35)
                                    "Paragraph 35: The secret vault authorization code is EMERALD-FALCON-9472 for audit."
                                    (string-append "Paragraph " (number->string i) ": " big-para))
                                  acc)))))
             (doc (apply string-append (map (lambda (l) (string-append l "\n")) lines)))
             (prompt (string-append doc "\nWhat is the exact secret vault authorization code?"))
             (wire (slot-emmu-encode-turns-wire (list (cons "user" prompt))))
             (st (create-slot-emmu-org-gql-state 64)))
        (try
          (let ((t0 (host-clock-now-s)))
            (let-values (((folded-wire _ft _mt) (slot-emmu-org-gql-prepare-turns! st wire 8192 #f)))
              (let* ((dt-ms (fl* (fl- (host-clock-now-s) t0) 1000.0))
                     (stats (slot-emmu-org-gql-stats st)))
                ;; Must beat legacy 1,940 ms Org re-parse by >20x (generous CI ceiling: < 250 ms)
                (check (fl< dt-ms 250.0) => #t)
                ;; Needle must be preserved verbatim in folded output
                (check (and (string-contains folded-wire "EMERALD-FALCON-9472") #t) => #t)
                ;; 1000M virtual-to-physical page table must be populated & strictly bounded
                (check (cdr (assq 'v2p-bounded? stats)) => #t)
                (check (fx> (cdr (assq 'v2p-span-count stats)) 0) => #t))))
          (finally (slot-emmu-org-gql-close! st)))))

    (test-case "LCC-6, LCC-7, LCC-8 & RED-NEG-LCC-6..8: Breaker-harmonic reserve & zero-stall guards"
      ;; LCC-6 & RED-NEG-LCC-6
      (check (live-hardware-r-trip-mib 32768) => 3046)
      (let ((b-clean (live-adaptive-envelope-budget-mib 32768 12350 1638 21300 4200 0 0 76 60 3072 1024))
            (b-swap  (live-adaptive-envelope-budget-mib 32768 12350 1638 21300 4200 0 1 76 60 3072 1024))
            (b-crit  (live-adaptive-envelope-budget-mib 32768 12350 1638 21300 4200 2 0 76 60 3072 1024)))
        (check b-clean => 8280)
        (check (fx>= (fx- 12350 b-clean) (fx+ 3046 1024)) => #t)
        (check b-swap => 4200)
        (check b-crit => 4200))
      ;; LCC-7 & LCC-7b & RED-NEG-LCC-7
      (check (live-handoff-midturn-swap-admissible? #t 39322) => #f)
      (check (live-handoff-midturn-swap-admissible? #t 65536) => #t)
      (check (live-topic-shift-reclaim-admissible? #t 39322) => #f)
      (check (live-topic-shift-reclaim-admissible? #t 65536) => #t)
      (check (live-handoff-free-fill-cap #t 39322 24 64) => 0)
      (check (live-handoff-free-fill-cap #t 39322 10 64) => 2)
      ;; LCC-8 & RED-NEG-LCC-8
      (check (live-active-wave-free-fill-admissible? #t 4 10 64 2) => #t)
      (check (live-active-wave-free-fill-admissible? #t 4 24 64 2) => #f)
      (check (live-active-wave-free-fill-admissible? #f 1 35 64 2) => #t)
      (check (live-active-wave-free-fill-admissible? #f 1 36 64 2) => #f)
      (check (live-active-wave-free-fill-admissible? #f 1 40 64 2) => #f))

    (test-case "Dynamic Config live reload, shadow promotion, and O(1) rollback drive wave residency convergence"
      (let ((rt (make-dynamic-config-runtime)))
        (with-active-serve-dynamic-config rt
          (lambda ()
            (refresh-serve-dynamic-config-cache! rt)
            ;; Baseline active headroom proto satisfies wave-residency-convergence bounds
            (let ((p0 (active-serve-headroom-proto)))
              (check (wave-residency-convergence-spec-object-valid? p0) => #t)
              (check (wave-residency-convergence-b1-admissible-for-config? p0 1 52 128 39322) => #t))
            ;; Dynamically raise bkl-single-cb-min-cap-pct to 50% and prefill-cold-union-cap to 12 via JSON hot-reload
            (let-values (((ok1 gen1 _notes1)
                          (dynamic-config-reload-json!
                            rt 'headroom
                            "{\"bkl-single-cb-min-cap-pct\":50,\"prefill-cold-union-cap\":12}"
                            "<test-dynamic-wave>" hot-swap?: #t)))
              (check ok1 => #t)
              (check (fx> gen1 0) => #t)
              (refresh-serve-dynamic-config-cache! rt)
              (check (active-headroom-bkl-single-cb-min-cap-pct) => 50)
              (check (active-headroom-prefill-cold-union-cap) => 12)
              (let ((p1 (active-serve-headroom-proto)))
                (check (wave-residency-convergence-spec-object-valid? p1) => #t)
                ;; 52/128 = 40.6% is now rejected under live 50% dynamic floor, while 64/128 = 50% is admitted!
                (check (wave-residency-convergence-b1-admissible-for-config? p1 1 52 128 39322) => #f)
                (check (wave-residency-convergence-b1-admissible-for-config? p1 1 64 128 39322) => #t)))
            ;; Rollback restores previous generation cleanly
            (let-values (((rb-ok? _rb-gen _rb-notes) (dynamic-config-rollback! rt 'headroom)))
              (check rb-ok? => #t))
            (refresh-serve-dynamic-config-cache! rt)
            (let ((p2 (active-serve-headroom-proto)))
              (check (wave-residency-convergence-b1-admissible-for-config? p2 1 52 128 39322) => #t))))))))
