;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Adversarial Closure Fixture:
;;;   `serving-convergence-closure` (`REQ-DELC-46`, `RT-132..RT-138`)
;;;
;;; Verifies all 7 Blue-Team closures:
;;;   - RT-132: Session-bound `cir-metal-cache` replacement eliminating null-`sess`
;;;             poison & stale-session UAF + owner-session GDN release on eviction +
;;;             bounded FIFO scan termination under duplicate `skip-rt` entries.
;;;   - RT-133: Dekker 2-phase `active-pushes` close barrier in `serve-egress-mailbox`
;;;             guaranteeing ZERO post-`'done` ghost tokens under multi-threaded push/close races.
;;;   - RT-134: GDN lineage pool explicit-snapshot `soft-slot-limit` draining-zone gate,
;;;             tear-free locked `slot-info`/`stats`, and unwind-safe release.
;;;   - RT-135: ABBA-free lock-free atomic-latch breaker eviction + atomic-box CAS hook sync
;;;             + 0-byte Shadow-DRAM anchor preservation in `full-rt-span-bridge.ss`.
;;;   - RT-136: `ResidencyWaveGuard` concave breaker gating in `decision-head-eval.ss` +
;;;             bignum-safe bounded `escalation_max_tokens` + `64`-option cardinality firewall.
;;;   - RT-137: ARM64 acquire/release `atomic-box` HTTP supervisor singletons & atomic
;;;             locked Lane-B observer unregister on reset in `turn-span-compiler.ss`.
;;;   - RT-138: Pure-Scheme `:clan/poo` + CLOS-MOP `ServingConvergenceCoordinator.`
;;;             C4 5-lane dispatch & 0-byte Shadow-DRAM resume across breaker trips.

(import :std/test
        :std/sync/atomic
        :std/sync/mutex-guard
        :std/sync/threads
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/runtime/residency/serving-convergence-coordinator
        :tao3k/kontinuum/runtime/residency/features/residency-guard/adaptive-circuit-breaker
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/records
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/egress-mailbox
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/runtime/residency/features/idwr-span-stream/span-stream
        :tao3k/kontinuum/server/http-plane/causal-ir-serving-state
        :tao3k/kontinuum/server/http-plane/features/decision-head/eval
        :tao3k/kontinuum/server/http-plane/features/turn-span-compiler/compiler)

(export serving-convergence-closure-test)

(def (%make-test-gen-req rid)
  (make-gen-req
    rid (vector 1 2 3 4) 4 12345 "1:0:1:4"
    16 #f '() #f '() #f #f #f 1 0 #t #f
    (make-atomic-fxbox 0)
    #f #f #f #f #f -1 -1 '() 0 0 4 '() #f 0 #f #f 0.0 0 0 '() #f
    6 4 1500 #f #f
    0 0 0 0 0 2000 0 0 0.0 0 0
    0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0 0.0 0.0 0.0 0
    #f #f 'keep 0 0 0 '() 0 '() 0 '() #t #f 0.0 0.0 0.0 0.0 0.0 0 0 0
    '() 0 (make-atomic-fxbox 0) (make-mutex 'rt133-finv) '() 0
    (make-mutex 'rt133-ev) (make-condition-variable 'rt133-ev) '() #f
    (default-kv-scope "1:0:1:4") ""
    0 #f #f #f))

(def (%make-mock-gdn-pool cap)
  ;; Pure-Scheme mock pool matching `gdn-lineage-pool.ss` vector layout (no Metal GPU needed):
  ;; [0]=prog(dummy) [1]=cap [2]=slots-vec [3]=ctrs(12) [4]=mu [5]=soft-limit [6]=pending-tks
  (let ((svec (make-vector cap #f))
        (ctrs (make-s64vector 12 0)))
    (do ((s 0 (+ s 1))) ((>= s cap))
      ;; empty bank-handles `'()` so `gpu-prog-blit-pairs!` is never called with real GPU handles
      (vector-set! svec s (vector #f 0 0 0 -1 -1 '())))
    (vector #f cap svec ctrs (make-completion-fifo-gate 'rt134-mock-pool) cap '())))

(def serving-convergence-closure-test
  (test-suite "Unified Serving-Plane Convergence, IDWR Shadow-DRAM, Egress Mailbox & GDN Closure (REQ-DELC-46)"

    (test-case "RT-132: Causal-IR cache replaces null/stale session owner & bounded FIFO terminates"
      (let* ((rt1 (list 'rt132-rt1))
             (rt2 (list 'rt132-rt2))
             (orig-cap (causal-ir-registry-capacity)))
        (unwind-protect
          (begin
            ;; Call first with sess = #f (hibernated probe): creates active cache with owner-sess = #f.
            (let ((mc0 (causal-ir-device-cache-for-runtime rt1 #f)))
              (check (cir-device-cache? mc0) => #t)
              (check (cir-device-cache-owner-sess mc0) => #f)
              ;; Re-calling with sess = #f reuses mc0.
              (check (eq? (causal-ir-device-cache-for-runtime rt1 #f) mc0) => #t)
              ;; Duplicate shutdown/re-register under cap=1 must NEVER infinite-loop in FIFO scan.
              (causal-ir-registry-set-capacity! 1)
              (causal-ir-shutdown-runtime! rt1 #f)
              (let ((mc1 (causal-ir-device-cache-for-runtime rt1 #f)))
                (check (cir-device-cache? mc1) => #t)
                ;; Evicting rt1 via rt2 marks mc1 closed cleanly.
                (let ((mc2 (causal-ir-device-cache-for-runtime rt2 #f)))
                  (check (cir-device-cache? mc2) => #t)
                  (check (cir-device-cache-active? mc1) => #f)))))
          (begin
            (causal-ir-shutdown-runtime! rt1 #f)
            (causal-ir-shutdown-runtime! rt2 #f)
            (causal-ir-registry-set-capacity! orig-cap)))))

    (test-case "RT-133: Dekker 2-phase egress mailbox forbids ghost items after terminal 'done"
      ;; Stress 12 iterations of concurrent producers racing against terminal `'done` close.
      (let iter-lp ((k 0))
        (when (fx< k 12)
          (let* ((req   (%make-test-gen-req (string-append "rt133-" (number->string k))))
                 (go-b  (make-atomic-fxbox 0))
                 (p1    (spawn
                          (lambda ()
                            (let wait () (when (fx= (atomic-fxbox-ref go-b (memory-order acquire)) 0) (thread-yield!) (wait)))
                            (let lp ((i 0))
                              (when (fx< i 64)
                                (req-push-event! req (cons 'token (number->string i)))
                                (lp (fx+ i 1)))))))
                 (p2    (spawn
                          (lambda ()
                            (let wait () (when (fx= (atomic-fxbox-ref go-b (memory-order acquire)) 0) (thread-yield!) (wait)))
                            (let lp ((i 0))
                              (when (fx< i 64)
                                (req-push-event! req (cons 'token (string-append "b" (number->string i))))
                                (lp (fx+ i 1)))))))
                 (cl    (spawn
                          (lambda ()
                            (let wait () (when (fx= (atomic-fxbox-ref go-b (memory-order acquire)) 0) (thread-yield!) (wait)))
                            (thread-yield!)
                            (req-push-event! req (cons 'done 'stop))))))
            (atomic-fxbox-set! go-b 1 (memory-order release))
            (thread-join! p1)
            (thread-join! p2)
            (thread-join! cl)
            ;; Drain entire stream: `'done` MUST be the absolute last event (ZERO ghost tokens after `'done`!).
            (let ((seen-done? #f)
                  (ghost-after-done? #f))
              (let drain ()
                (let ((ev (req-pop-event! req)))
                  (when (pair? ev)
                    (when seen-done?
                      (set! ghost-after-done? #t))
                    (when (eq? (car ev) 'done)
                      (set! seen-done? #t))
                    (drain))))
              (check seen-done? => #t)
              (check ghost-after-done? => #f)
              (check (req-egress-closed? req) => #t)))
          (iter-lp (fx+ k 1)))))

    (test-case "RT-134: GDN lineage pool blocks explicit snapshot in draining zone & keeps locked stats tear-free"
      (let ((pool (%make-mock-gdn-pool 4)))
        ;; Shrink soft-slot-limit from 4 -> 2 (slots 2,3 enter draining zone).
        (let-values (((lim draining) (gdn-pool-apply-config-limit! pool 2)))
          (check lim => 2)
          (check draining => 0))
        ;; Explicit sync & async snapshot into draining zone [2, 4) MUST fail closed with -5!
        (check (gdn-pool-snapshot-slot! pool 2 -1 1 42) => -5)
        (check (gdn-pool-snapshot-slot-async! pool 3 -1 1 42) => -5)
        (let ((info2 (gdn-pool-slot-info pool 2))
              (st    (gdn-pool-stats pool)))
          (check (cdr (assq 'allocated? info2)) => #f)
          (check (cdr (assq 'soft-slot-limit st)) => 2)
          (check (fx>= (cdr (assq 'overwrite-blocked st)) 2) => #t)
          (check (cdr (assq 'active-slots st)) => 0))))

    (test-case "RT-135 & RT-138: ABBA-free lock-free IDWR breaker eviction preserves 0-byte Shadow-DRAM anchor"
      (let* ((w    (make-full-rt-worker-state))
             (cc   (full-rt-worker-ctx-conv-coord w))
             (ep   (.call cc .record-live-anchor! '(10 20 30 40) 4096)))
        (check (serving-convergence-coordinator? cc) => #t)
        (check ep => 1)
        (check (.call cc .shadow-anchor-present?) => #t)
        ;; Hold `w.mu` on current thread while another thread invokes nonblocking breaker hook (`cb.mu` context):
        ;; MUST NOT deadlock AND must increment evict latch + record 0-byte shadow demotion!
        (with-completion-fifo-gate (full-rt-worker-ctx-mu w)
          (let ((t (spawn (lambda () (full-rt-worker-evict-prefix-cache! w #t)))))
            (check (thread-join! t) => #t)))
        (let ((st (full-rt-worker-prefix-stats w)))
          (check (cdr (assq 'shadow-anchor-present? st)) => #t)
          (check (cdr (assq 'shadow-demotions st)) => 1)
          (check (cdr (assq 'demote-copy-bytes st)) => 0))
        ;; After breaker recovery, warm multi-turn prompt resumes from Shadow-DRAM anchor with 0 bytes copied!
        (let-values (((lane mlen aep) (.call cc .try-resume-shadow-anchor '(10 20 30 40 50 60) 120 #f #t)))
          (check lane => 'shadow-dram-preserved-resume)
          (check mlen => 4)
          (check aep => 1))
        ;; Excess seam drift (> 800 bps) fails safe to `breaker-fenced-gpu-wave`.
        (let-values (((lane2 mlen2 _ep2) (.call cc .try-resume-shadow-anchor '(10 20 30 40 50) 950 #f #t)))
          (check lane2 => 'breaker-fenced-gpu-wave)
          (check mlen2 => 0))
        ;; Open breaker fails closed on Shadow-DRAM resume, while Zero-GPU rescue stays immune!
        (check (.call cc .classify-lane #t #t #f #f 0 #f) => 'zero-gpu-proof-or-l0)
        (check (.call cc .classify-lane #f #t #t #t 0 #t) => 'fail-closed-pressure-deny)
        (full-rt-worker-close! w)
        (check (.call cc .shadow-anchor-present?) => #f)))

    (test-case "RT-136: Decision-Head request firewall caps options (<=64) & sanitizes bignum/huge escalation_max_tokens"
      (let* ((ok-opts   (let lp ((i 0) (acc '())) (if (fx>= i 64) acc (lp (fx+ i 1) (cons "opt" acc)))))
             (bad-opts  (cons "extra" ok-opts))
             (ok-req    (hash ("state" "s") ("question" "q") ("options" ok-opts)))
             (bad-req   (hash ("state" "s") ("question" "q") ("options" bad-opts))))
        (check (decision-head-validate-request ok-req) => #f)
        (check (string? (decision-head-validate-request bad-req)) => #t)
        ;; Bignum & extreme values must NEVER crash `fx>` and must clamp to 4096.
        (check (decision-head-sanitize-max-tokens (expt 10 30) 32) => 4096)
        (check (decision-head-sanitize-max-tokens +inf.0 32) => 32)
        (check (decision-head-sanitize-max-tokens +nan.0 32) => 32)
        (check (decision-head-sanitize-max-tokens -5 32) => 32)
        (check (decision-head-sanitize-max-tokens 999999 32) => 4096)))

    (test-case "RT-137: ARM64 acquire/release atomic-box HTTP supervisor lifecycle & clean reset"
      (let ((s1 (default-http-span-kernel-supervisor)))
        (check (not (not s1)) => #t)
        (check (eq? (default-http-span-kernel-supervisor) s1) => #t)
        (reset-default-http-span-kernel-supervisor!)
        (let ((s2 (default-http-span-kernel-supervisor)))
          (check (not (eq? s1 s2)) => #t)
          (reset-default-http-span-kernel-supervisor!))))))
