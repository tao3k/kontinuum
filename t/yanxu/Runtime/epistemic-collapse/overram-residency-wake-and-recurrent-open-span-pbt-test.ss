;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for `SMH-2`:
;;;   - `SMH-2a`: Live-`hot0` silence-warm premount deficit & single-shot mid-turn residency canary wake
;;;   - `SMH-2b`: Universal `SG-9` recurrent + native MTP open-span admission, `0-ULP` rewind action,
;;;               & Over-RAM recurrent structural cert rank
;;;   - `SMH-2c`: Tight-residency adaptive speculative row mass floor (`split-ind-row-floor-q16`)
;;;
;;; Bound 1-to-1 with `OverramResidencyWakeAndRecurrentOpenSpanLaw.lean` &
;;; `overram_residency_wake_and_recurrent_open_span_spec.qnt`.

(import :std/test
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/runtime/wavefront/epistemic-collapse-moe-fastpath
        :tao3k/kontinuum/runtime/epistemic-collapse/speculative-roi-gate
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/slab-convergence
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/core-ir)

(export overram-residency-wake-and-recurrent-open-span-pbt-test)

(def overram-residency-wake-and-recurrent-open-span-pbt-test
  (test-suite "SMH-2 Over-RAM Residency Wake, Recurrent SG-9 Open-Span & Adaptive Row Floor PBT"

    (test-case "SMH-2a: live-hot0 premount deficit lifts cold Turn 1 while preserving >= 16 dynamic reserve"
      ;; Counterexample 1: cold hot0=22, cap=151, E=256 -> lifts to 103 >= 77 (30%*256), reserve 151-103=48 >= 16.
      (let ((add (ect-moe-premount-deficit-slots 22 151 256 40 16)))
        (check add => 81)
        (check (fx>= (fx+ 22 add) 77) => #t)
        (check (fx<= (fx+ 22 add 16) 151) => #t))
      ;; Tight cap=84, E=256: goal = min(84-16=68, 103) = 68 -> add = 46, strictly reserves 16 slots!
      (let ((add (ect-moe-premount-deficit-slots 22 84 256 40 16)))
        (check add => 46)
        (check (fx= (fx+ 22 add 16) 84) => #t))
      ;; Exhaustive grid property: never exceeds cap - reserve!
      (do ((cap 32 (fx+ cap 17))) ((fx> cap 256))
        (do ((h0 0 (fx+ h0 13))) ((fx> h0 (fx- cap 16)))
          (let ((add (ect-moe-premount-deficit-slots h0 cap 256 40 16)))
            (check (fx>= add 0) => #t)
            (check (fx<= (fx+ h0 add 16) cap) => #t)))))

    (test-case "SMH-2a: single-shot mid-turn residency crossing canary wake (at most once per turn)"
      ;; Cold start (22) -> warm live (96 >= 30%*256=77 and >= 50%*151=76) wakes ONCE!
      (check (overram-midturn-residency-canary-wake? #t #t #t #f 22 96 151 256) => #t)
      ;; Second wake strictly blocked (`wake-used? = #t`)!
      (check (overram-midturn-residency-canary-wake? #t #t #t #t 22 96 151 256) => #f)
      ;; Still cold (`live-hot0 = 60 < 77`) never wakes!
      (check (overram-midturn-residency-canary-wake? #t #t #t #f 22 60 151 256) => #f)
      ;; In-RAM / non-split / non-cooldown never wakes!
      (check (overram-midturn-residency-canary-wake? #f #t #t #f 22 96 151 256) => #f)
      (check (overram-midturn-residency-canary-wake? #t #f #t #f 22 96 151 256) => #f)
      (check (overram-midturn-residency-canary-wake? #t #t #f #f 22 96 151 256) => #f)
      ;; Already-warm start (`80`) with tiny growth (`85`, < 10%*256=26) does not thrash,
      ;; whereas +10% growth (`110`, delta=30 >= 26) wakes once!
      (check (overram-midturn-residency-canary-wake? #t #t #t #f 80 85 151 256) => #f)
      (check (overram-midturn-residency-canary-wake? #t #t #t #f 80 110 151 256) => #t))

    (test-case "SMH-2b: universal open-span runner admission, 0-ULP recurrent rewind & Over-RAM cert rank"
      ;; Greedy pure-attention DFlash & recurrent native MTP both admitted; non-greedy rejected!
      (check (open-span-wave-runner-admissible? 0 #t #f #f) => #t)
      (check (open-span-wave-runner-admissible? 0 #f #t #t) => #t)
      (check (open-span-wave-runner-admissible? 0 #f #t #f) => #f)
      (check (open-span-wave-runner-admissible? 100 #t #f #t) => #f)
      ;; Recurrent GDN NEVER returns `'kv-only`, enforces exact restore/replay or fail-closed!
      (check (recurrent-open-span-rewind-action #f 100 104 102 #t 4) => 'kv-only)
      (check (recurrent-open-span-rewind-action #t 100 104 104 #t 4) => 'none)
      (check (recurrent-open-span-rewind-action #t 100 104 102 #t 4) => 'recur-restore-replay)
      (check (recurrent-open-span-rewind-action #t 100 104 100 #f 1) => 'recur-restore-zero)
      (check (recurrent-open-span-rewind-action #t 100 104 102 #f 4) => 'fail-closed)
      (check (recurrent-open-span-rewind-action #t 100 104 99  #t 4) => 'fail-closed)
      (check (recurrent-open-span-rewind-action #t 100 104 105 #t 4) => 'fail-closed)
      ;; Over-RAM recurrent unlocks BoundedKl (`0`) even with `prewired-min-rank = 1`,
      ;; while In-RAM recurrent preserves Argmax (`>= 1`)!
      (check (ecc-structural-decode-cert-rank #t #f #f #f #t 0 0) => 0)
      (check (ecc-structural-decode-cert-rank #t #f #f #f #t 0 1) => 0)
      (check (ecc-structural-decode-cert-rank #t #t #f #f #t 0 0) => 1)
      (check (ecc-structural-decode-cert-rank #t #t #t #t #f 0 1) => 0))

    (test-case "SMH-2c: asymmetric speculative row floor bounds spec rows <= 39322 for Over-RAM 1-CB"
      ;; Speculative rows `b >= 1` stay `<= 39322` (avoiding 9x cold-copy cliff on `cap = 84`),
      ;; while Row 0 keeps `fl-eff` and `ZeroUlpExact` (`>= 65536`) stays `65536`!
      (check (split-ind-row-floor-q16 4 1 49152 49152) => 39322)
      (check (split-ind-row-floor-q16 4 0 49152 49152) => 49152)
      (check (split-ind-row-floor-q16 4 1 49152 65536) => 65536))

    (test-case "SMH-2 single-source defprotocol-snapshot, POO sum type & OpenSpanRunnerIface"
      ;; Every rewind action satisfies `OpenSpanRewindActionType` (`:clan/poo/type`).
      (for-each (lambda (act) (check (element? OpenSpanRewindActionType act) => #t))
                '(none kv-only recur-restore-zero recur-restore-replay fail-closed))
      (check (element? OpenSpanRewindActionType 'bogus-action) => #f)
      ;; Single-source `defprotocol-snapshot` `open-span-tail-ctx` (struct + checked ctor + invariant).
      (let ((tc (make-open-span-tail-ctx/checked 100 104 2 99 "," '(7) "")))
        (check (open-span-tail-ctx? tc) => #t)
        (check (open-span-tail-ctx-pos0 tc) => 100)
        (check (open-span-tail-ctx-after-str tc) => ","))
      (check-exception (make-open-span-tail-ctx/checked 105 104 2 99 "," '(7) "") (lambda (_e) #t))
      ;; Typed `:std/interface` `OpenSpanRunnerIface` dispatch (zero dummy args / symbol tags!).
      (let* ((log '())
             (r (make-closure-open-span-runner-iface
                  (lambda () (set! log (cons 'init log)) 0)
                  (lambda (ft) (set! log (cons (list 'pre ft) log)) 0)
                  (lambda (p0 ts) (set! log (cons (list 'sync p0 (length ts)) log)) 0)
                  (lambda () (set! log (cons 'kv log)) 0)
                  (lambda (rt) (set! log (cons (list 'rw rt) log)) #t)
                  (lambda (ct mx _on _fl _st _wc _ex) (set! log (cons (list 'run ct mx) log)) 1))))
        (check (OpenSpanRunnerIface? r) => #t)
        (OpenSpanRunnerIface-init-prompt! r)
        (OpenSpanRunnerIface-pre-delta! r 42)
        (OpenSpanRunnerIface-sync-mtp-delta! r 10 '(42 43))
        (OpenSpanRunnerIface-sync-kv! r)
        (check (OpenSpanRunnerIface-rewind-to! r 11) => #t)
        (check (OpenSpanRunnerIface-run-span! r 43 8 void void (lambda () #t) #f #f) => 1)
        (check (reverse log) => '(init (pre 42) (sync 10 2) kv (rw 11) (run 43 8)))))))
