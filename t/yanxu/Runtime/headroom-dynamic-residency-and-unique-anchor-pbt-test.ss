;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Constructive Counterexample Tests (`[RED-NEG-HDRUA-1..6]`)
;;; for Dynamic Configuration Obligation G (`models x headroom`), 30% Base-Core
;;; residency ratios, Step-4 prefill cold-union single-microwave compaction,
;;; Shannon zero-entropy unique-anchor suffix drafting, post-birth/degraded
;;; breaker guard, and tight-UMA thinking certificate decoupling.

(import :std/test
        (only-in :clan/poo/object .@ .call object?)
        :tao3k/kontinuum/profiles/inference/headroom-overclock
        :tao3k/kontinuum/profiles/inference/objects
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/dynamic-config-coupled
        :tao3k/kontinuum/runtime/config/active-snapshot
        :tao3k/kontinuum/std/algorithms/wave-residency-convergence
        :tao3k/kontinuum/std/algorithms/suffix-automaton
        :tao3k/kontinuum/std/algorithms/breaker-birth-and-sse-framing-policy)

(export headroom-dynamic-residency-and-unique-anchor-pbt-test)

(def (throws? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def headroom-dynamic-residency-and-unique-anchor-pbt-test
  (test-suite "Dynamic Config Obligation G, Residency & Unique-Anchor PBT"
    (test-case "HeadroomOverclockEngine contract & ModelProfile residency bindings"
      (check (.@ HeadroomOverclockEngine. moe-burst-normal) => 16)
      (check (.@ HeadroomOverclockEngine. moe-burst-warn) => 10)
      (check (.@ HeadroomOverclockEngine. prefill-cold-union-cap) => 8)
      (check (.@ HeadroomOverclockEngine. think-min-bkl-residency-pct) => 26)
      (check (.@ HeadroomOverclockEngine. bkl-single-cb-min-cap-pct) => 28)
      (check (.@ HeadroomOverclockEngine. mtp-min-avail-mib) => 6144)
      (check (.@ HeadroomOverclockEngine. mtp-rollout-cap) => 2)
      (check (.@ HeadroomOverclockEngine. unique-anchor-suffix-enabled) => #t)
      ;; Fail-closed rejections for out-of-range burst / warn > normal / invalid MTP
      (check (throws? (lambda () (validate-headroom-overclock-preset! (.call HeadroomOverclockEngine. .derive '((moe-burst-normal . 64)))))) => #t)
      (check (throws? (lambda () (validate-headroom-overclock-preset! (.call HeadroomOverclockEngine. .derive '((moe-burst-normal . 12) (moe-burst-warn . 16)))))) => #t)
      (check (throws? (lambda () (validate-headroom-overclock-preset! (.call HeadroomOverclockEngine. .derive '((bkl-single-cb-min-cap-pct . 10)))))) => #t)
      (check (throws? (lambda () (validate-headroom-overclock-preset! (.call HeadroomOverclockEngine. .derive '((mtp-min-avail-mib . 1024)))))) => #t)
      ;; Both sparse-MoE ModelProfiles bind dedicated 30% Base-Core residency profiles
      (let* ((qprof (resolve-model-profile 'qwen4-35b-a3b))
             (gprof (resolve-model-profile 'gemma-4-26b-a4b))
             (qres  (model-profile-expert-residency-profile qprof))
             (gres  (model-profile-expert-residency-profile gprof)))
        (check (object? qres) => #t)
        (check (object? gres) => #t)
        (check (.@ qres profile-id) => 'qwen4-35b-a3b-expert-residency)
        (check (.@ gres profile-id) => 'gemma4-26b-a4b-expert-residency)
        (check (.@ qres base-core-ratio-q16) => 19661)
        (check (.@ gres base-core-ratio-q16) => 19661)))

    (test-case "Dynamic Config Obligation G doctor & wait-free cli-bridge headroom cache"
      (let ((rt (make-dynamic-config-runtime DefaultConfigInterface.)))
        (with-active-serve-dynamic-config rt
          (lambda ()
            (let* ((doc  (dynamic-config-doctor-hash rt))
                   (rows (hash-get doc "obligations"))
                   (obg  (let lp ((xs rows))
                           (cond ((null? xs) #f)
                                 ((equal? (hash-get (car xs) "id") "headroom-serving-residency-coherency") (car xs))
                                 (else (lp (cdr xs)))))))
              (check (hash-get doc "ok") => #t)
              (check (>= (hash-get doc "checked_count") 7) => #t)
              (check (and obg (hash-get obg "ok")) => #t)
              (check (active-headroom-moe-burst-normal) => 16)
              (check (active-headroom-moe-burst-warn) => 10)
              (check (active-headroom-bkl-single-cb-min-cap-pct) => 28)
              (check (active-headroom-unique-anchor-suffix-enabled?) => #t))
            ;; Hot-reload headroom domain atomically and observe wait-free update
            (dynamic-config-reload-json!
              rt 'headroom
              "{\"moe-burst-normal\":20,\"moe-burst-warn\":12,\"unique-anchor-suffix-enabled\":false}")
            (check (> (dynamic-config-active-gen rt 'headroom) 0) => #t)
            (refresh-serve-dynamic-config-cache! rt)
            (check (active-headroom-moe-burst-normal) => 20)
            (check (active-headroom-moe-burst-warn) => 12)
            (check (active-headroom-unique-anchor-suffix-enabled?) => #f)))))

    (test-case "Prefill Step-4 cold-union cap guarantees <= 12 cold experts/layer, LCC-3e mass floor & spine exactness"
      ;; 64 rows, K=8, E=256: 5 resident core experts (`0..4` in each non-spine row = 62.5% >= 60% LCC-3e floor)
      ;; plus 3 rotating cold tail experts per row (`stage-cap=48, cold-cap=6`).
      ;; Verifies non-spine cold tail is compacted to <= 12 distinct cold experts while spine row stays 100% exact.
      (let* ((B 64) (K 8) (E 256)
             (ids (make-u32vector (* B K) 0))
             (ws  (make-f32vector (* B K) 0.125))
             (e2s (make-s32vector E -1)))
        (do ((r 0 (+ r 1))) ((>= r 5)) (s32vector-set! e2s r r))
        (do ((b 0 (+ b 1))) ((>= b B))
          (if (= b (- B 1))
            (do ((k 0 (+ k 1))) ((>= k K))
              (u32vector-set! ids (+ (* b K) k) (+ 200 k)))
            (begin
              (do ((k 0 (+ k 1))) ((>= k 5))
                (u32vector-set! ids (+ (* b K) k) k))
              (do ((k 5 (+ k 1))) ((>= k K))
                (u32vector-set! ids (+ (* b K) k) (+ 10 (modulo (+ (* b 3) k) 180)))))))
        (let-values (((_zw cd _rp _re _ren? _pfp)
                      (live-prefill-residency-union-compact! B K E ids ws e2s 48 6 39322 3 (- B 1))))
          ;; Count distinct surviving COLD experts (`e2s[e] < 0`) across all 64 rows
          (let ((seen (make-u8vector E 0)) (cnt 0))
            (do ((i 0 (+ i 1))) ((>= i (* B K)))
              (let ((e (u32vector-ref ids i)) (w (f32vector-ref ws i)))
                (when (and (< e E) (> w 0.0) (< (s32vector-ref e2s e) 0) (= (u8vector-ref seen e) 0))
                  (u8vector-set! seen e 1)
                  (set! cnt (+ cnt 1)))))
            (check (> cd 0) => #t)
            (check (<= cnt 12) => #t))
          ;; Final spine row (B - 1) must be 100% literal exact (0 dropped experts!)
          (do ((k 0 (+ k 1))) ((>= k K))
            (check (u32vector-ref ids (+ (* (- B 1) K) k)) => (+ 200 k)))))
      ;; LCC-3e mass-floor fail-closed check: 0 resident experts + uniform 0.125 weights across disjoint rows
      ;; refuses tail amplification when kept mass < 60% (`39322/65536`), keeping un-admitted rows exact.
      (let* ((B 8) (K 8) (E 256)
             (ids (make-u32vector (* B K) 0))
             (ws  (make-f32vector (* B K) 0.125))
             (e2s (make-s32vector E -1)))
        (do ((b 0 (+ b 1))) ((>= b B))
          (do ((k 0 (+ k 1))) ((>= k K))
            (u32vector-set! ids (+ (* b K) k) (+ (* b K) k))))
        (let-values (((_zw _cd rp re _ren? _pfp)
                      (live-prefill-residency-union-compact! B K E ids ws e2s 48 6 39322 3 (- B 1))))
          (check (= (+ rp re) B) => #t)
          (check (>= re 1) => #t)))
      ;; ZeroUlpExact (`floor-q16 = 65536`) must perform literal 0 mutations
      (let* ((ids (u32vector 1 2 3 4 5 6 7 8))
             (ws  (f32vector 0.25 0.25 0.25 0.25 0.25 0.25 0.25 0.25))
             (e2s (make-s32vector 16 -1)))
        (let-values (((zw cd rp re ren? pfp)
                      (live-prefill-residency-union-compact! 2 4 16 ids ws e2s 8 4 65536 2 1)))
          (check (list zw cd rp re ren? pfp) => '(0 0 0 2 #f 0)))))

    (test-case "Shannon zero-entropy unique-anchor suffix drafter ([RED-NEG-HDRUA-5])"
      ;; Prompt contains rare unique entity `[101 102 -> 103 104 105]` and ambiguous stopword `[10 20 -> 30 / 40]`
      (let* ((sd   (make-suffix-drafter 2 8 256))
             (out  (make-s32vector 8 0))
             (toks (make-s32vector 8 0))
             (pars (make-s32vector 8 -1)))
        (suffix-drafter-ingest-list! sd '(10 20 30 99 10 20 40 98 101 102 103 104 105 97 101 102))
        ;; Standard min-n=4 misses, but unique-short?=#t hits `[101 102]` (H=0) -> proposes `[103 104 105]`!
        (check (suffix-drafter-propose-into! sd 6 out 0 4 #f) => 0)
        (let ((n (suffix-drafter-propose-into! sd 6 out 0 4 #t)))
          (check (>= n 3) => #t)
          (check (list (s32vector-ref out 0) (s32vector-ref out 1) (s32vector-ref out 2)) => '(103 104 105)))
        ;; Tree mode with unique-short?=#t also proposes the unique anchor chain
        (let ((tn (suffix-drafter-propose-tree sd 102 6 2 toks pars 4 #t)))
          (check (>= tn 4) => #t)
          (check (s32vector-ref toks 1) => 103))
        ;; Ambiguous stopword `[10 20]` (followed by both 30 and 40 -> H > 0) MUST BE REJECTED!
        (suffix-drafter-ingest-list! sd '(88 10 20))
        (check (suffix-drafter-propose-into! sd 6 out 0 4 #t) => 0)
        ;; Repeated 3-occurrence anchor `[50 51 -> 52]` (count = 3 > 2) MUST BE REJECTED!
        (suffix-drafter-ingest-list! sd '(50 51 52 70 50 51 52 71 50 51 52 72 50 51))
        (check (suffix-drafter-propose-into! sd 6 out 0 4 #t) => 0)))

    (test-case "Breaker guard & tight-UMA thinking bridge decoupling ([RED-NEG-HDRUA-3/4])"
      (check (breaker-open-should-refresh-host-telemetry? 'closed) => #f)
      (check (breaker-open-should-refresh-host-telemetry? 'degraded) => #f)
      (check (breaker-open-should-refresh-host-telemetry? 'open) => #t)
      (check (live-slab-bridge-coupling-admissible? 65 256 0 75) => #f)
      (check (live-slab-bridge-coupling-admissible? 65 256 1 75) => #t))))
