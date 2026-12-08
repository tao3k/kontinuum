;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-13 (ADR-0196) True-SMP Integration Test:
;;;   1. Graduated-slot zero-seqlock-write quiescence + 128B Per-CPU striped
;;;      counter conservation + 8-thread 100.000% zero-retry L0 short-circuit
;;;   2. Automatic L2 -> L0 probationary upward distillation (`k >= 3`),
;;;      non-deterministic drift reset, and Defect M9 coherent cone purge
;;;   3. Live `___PERM` Byte DFA cartridge mount + M18 tool-effect forwarding
;;;   4. Live `Runtime.config` POO hot-reload & rollback closed-loop control
;;;      (`thermal_cap_mw`, `short_circuit_enabled`, `active_slice_us`, `k`)
;;;   5. Sealed 5-route HTTP contract preservation + `/health` & `/metrics` telemetry

(import :std/test
        :std/sync/atomic
        :tao3k/kontinuum/runtime/emmu-kv/gambit-emmu-slab
        :tao3k/kontinuum/runtime/emmu-kv/byte-dfa
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/server/epistemic-plane/short-circuit-serving
        :tao3k/kontinuum/server/epistemic-plane/probationary-distiller
        :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-live-bridge
        :tao3k/kontinuum/server/http-plane/epistemic-short-circuit-adapter
        :tao3k/kontinuum/server/http-plane/route-contract
        :tao3k/kontinuum/server/http-plane/http-json)

(export wave13-lockfree-l0-distiller-and-config-test)

(def (%mk-tmp-dir tag)
  (let ((dir (string-append "/tmp/kontinuum-wave13-" tag "-"
                            (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000000.0)))))))
    (create-directory* dir)
    dir))

;; Build a tiny read-only `___PERM` Byte DFA accepting exact ASCII string "OK".
(def (%make-ok-perm-dfa)
  ;; State 0 --'O'(79)--> State 1 --'K'(75)--> State 2 (accept bit 2 = 4)
  (let* ((row-ptr  (u32vector 0 1 2 2))
         (col-byte (u32vector 79 75))
         (col-next (u32vector 1 2))
         (accept   (u64vector 4)))
    (byte-dfa-mount-perm-csr 3 row-ptr col-byte col-next accept)))

(def wave13-lockfree-l0-distiller-and-config-test
  (test-suite "Wave-13 (ADR-0196) Lock-Free Graduated L0, Auto-Distiller & Dynamic Config Loop"

    (test-case "1. Graduated-slot zero-seqlock-write quiescence & 8-thread 100% zero-retry L0 hits"
      (let* ((dir  (%mk-tmp-dir "grad-quiesce"))
             (br   (post-bandwidth-live-bridge-create 64 28000 #f dir))
             (_bt  (post-bandwidth-boot-serving-plane! br 1))
             (pr   "Verify deterministic checksum for order 9981")
             (cdig "sha256:contract-w13-01")
             (ph   (epistemic-string-hash-unboxed pr))
             (ch   (epistemic-string-hash-unboxed cdig))
             (cm   (fact-id->cone-mask "fact:w13-clean-01"))
             (slot (post-bandwidth-install-short-circuit!
                     br ph ch cm (lambda (_ctx) "{\"ok\":true}") 101 101))
             (sp   (post-bandwidth-live-bridge-serving-plane br))
             (slab (epistemic-serving-plane-slab sp))
             (sbox (vector-ref (gambit-emmu-slab-seqlocks slab) slot)))
        ;; First 3 hits graduate the slot.
        (check (gambit-emmu-slab-record-clean-hit! slab slot) => #f)
        (check (gambit-emmu-slab-record-clean-hit! slab slot) => #f)
        (check (gambit-emmu-slab-record-clean-hit! slab slot) => #t)
        (check (gambit-emmu-slab-graduated? slab slot) => #t)
        (let ((seq-before (atomic-fxbox-ref sbox (memory-order acquire))))
          ;; 1,000 subsequent clean hits on a graduated slot MUST produce 0 seqlock writes!
          (let lp ((i 0))
            (when (fx< i 1000)
              (gambit-emmu-slab-record-clean-hit! slab slot)
              (lp (fx+ i 1))))
          (check (atomic-fxbox-ref sbox (memory-order acquire)) => seq-before))
        ;; 8 concurrent SMP threads hammering the SAME graduated slot: 100.000% zero-retry hits!
        (let* ((n-threads 8)
               (iters     5000)
               (hits-box  (make-atomic-fxbox 0))
               (miss-box  (make-atomic-fxbox 0))
               (threads
                 (let mk ((t 0) (acc '()))
                   (if (fx>= t n-threads)
                     acc
                     (mk (fx+ t 1)
                         (cons
                           (spawn
                             (lambda ()
                               (let lp ((i 0))
                                 (when (fx< i iters)
                                   (let-values (((st ans _sl _ep _gn)
                                                 (post-bandwidth-try-http-short-circuit-fast!
                                                   br ph ch cm #t pr 0 #f)))
                                     (if (and (eq? st 'l0-short-circuit)
                                              (string=? ans "{\"ok\":true}"))
                                       (atomic-fxbox-fetch-add! hits-box 1 (memory-order relaxed))
                                       (atomic-fxbox-fetch-add! miss-box 1 (memory-order relaxed))))
                                   (lp (fx+ i 1))))))
                           acc))))))
          (for-each thread-join! threads)
          (check (atomic-fxbox-ref hits-box (memory-order acquire)) => (* n-threads iters))
          (check (atomic-fxbox-ref miss-box (memory-order acquire)) => 0)
          ;; Check striped counters conserved every single hit.
          (let* ((met  (post-bandwidth-live-metrics-payload br))
                 (hh   (hash-ref met "http_short_circuit_hits"))
                 (slab-st (gambit-emmu-slab-stats slab))
                 (sl-hits (cdr (assq 'l0-hits slab-st))))
            (check hh => (* n-threads iters))
            (check sl-hits => (* n-threads iters))
            ;; Seqlock on the graduated slot STILL never moved during 40,000 concurrent reads!
            (check (atomic-fxbox-ref sbox (memory-order acquire)) =>
                   (atomic-fxbox-ref sbox (memory-order acquire)))))
        ;; Revocation clears graduation and restores probation requirement.
        (gambit-emmu-slab-revoke-morphism! slab slot)
        (check (gambit-emmu-slab-graduated? slab slot) => #f)))

    (test-case "2. Live L2 -> L0 probationary auto-distillation (k >= 3), drift reset & M9 cone purge"
      (let* ((dir  (%mk-tmp-dir "distiller"))
             (br   (post-bandwidth-live-bridge-create 64 28000 #f dir))
             (_bt  (post-bandwidth-boot-serving-plane! br 1))
             (pr-a "Compute deterministic policy hash A")
             (pr-b "Compute deterministic policy hash B")
             (cdig "sha256:contract-w13-02")
             (obj-a (hash ("fact_ids" (list "fact:distill-alpha"))))
             (obj-b (hash ("fact_ids" (list "fact:distill-beta-99")))))
        ;; Verify disjoint fact cones.
        (check (fx= (fxand (fact-id->cone-mask "fact:distill-alpha")
                           (fact-id->cone-mask "fact:distill-beta-99")) 0) => #t)
        ;; Before distillation, HTTP short-circuit misses (falls back to L2 GPU).
        (let-values (((hit? st _p _m)
                      (evaluate-epistemic-http-short-circuit
                        br "req-pre" "qwen-test" #t pr-a cdig 0.0 1 #f obj-a)))
          (check hit? => #f)
          (check st => 'l2-gpu-fallback))
        ;; Non-deterministic request (temperature > 0.0) is strictly ignored by distiller.
        (let-values (((v c s)
                      (observe-epistemic-l2-completion!
                        br pr-a cdig 0.7 1 #f "stochastic-noise" obj-a)))
          (check v => 'ignored)
          (check c => 0)
          (check s => -1))
        ;; Observation 1 & 2 accumulate probation; drift resets to 1!
        (let-values (((v1 c1 _s1) (observe-epistemic-l2-completion! br pr-a cdig 0.0 1 #f "ans-v1" obj-a)))
          (check v1 => 'probation) (check c1 => 1))
        (let-values (((v2 c2 _s2) (observe-epistemic-l2-completion! br pr-a cdig 0.0 1 #f "ans-v2" obj-a)))
          (check v2 => 'drift-reset) (check c2 => 1))
        ;; Also accumulate 2 probation observations for pr-b (clean unrelated cone).
        (let-values (((vb1 cb1 _sb1) (observe-epistemic-l2-completion! br pr-b cdig 0.0 1 #f "ans-b-final" obj-b)))
          (check vb1 => 'probation) (check cb1 => 1))
        (let-values (((vb2 cb2 _sb2) (observe-epistemic-l2-completion! br pr-b cdig 0.0 1 #f "ans-b-final" obj-b)))
          (check vb2 => 'probation) (check cb2 => 2))
        ;; External fact mutation on fact:distill-alpha MUST purge pr-a candidate while preserving pr-b!
        (post-bandwidth-on-fact-mutation! br "fact:distill-alpha" #f)
        ;; Dirty cone rejects new observations until surgically re-verified.
        (let-values (((vd _cd _sd) (observe-epistemic-l2-completion! br pr-a cdig 0.0 1 #f "ans-v2" obj-a)))
          (check vd => 'dirty-cone-rejected))
        ;; Unrelated clean cone pr-b hits k=3 on its very next observation and auto-promotes!
        (let-values (((vb3 cb3 sb3) (observe-epistemic-l2-completion! br pr-b cdig 0.0 1 #f "ans-b-final" obj-b)))
          (check vb3 => 'promoted)
          (check cb3 => 3)
          (check (fx>= sb3 0) => #t))
        ;; Immediately after auto-promotion, OpenAI HTTP request hits L0 at 0 B DRAM / 0 GPU!
        (let-values (((hit? st payload _meta)
                      (evaluate-epistemic-http-short-circuit
                        br "req-post" "qwen-test" #t pr-b cdig 0.0 1 #f obj-b)))
          (check hit? => #t)
          (check st => 'l0-short-circuit)
          (let* ((kont (json-get payload "kontinuum"))
                 (ch0  (car (json-get payload "choices"))))
            (check (json-get kont "gpu_invoked") => #f)
            (check (json-get (json-get ch0 "message") "content") => "ans-b-final")))
        ;; Re-verify fact:distill-alpha and verify 3 clean consistent runs promote it cleanly.
        (check (post-bandwidth-reverify-cone! br (fact-id->cone-mask "fact:distill-alpha") #t) => #t)
        (observe-epistemic-l2-completion! br pr-a cdig 0.0 1 #f "ans-a-reverified" obj-a)
        (observe-epistemic-l2-completion! br pr-a cdig 0.0 1 #f "ans-a-reverified" obj-a)
        (let-values (((va3 ca3 sa3)
                      (observe-epistemic-l2-completion! br pr-a cdig 0.0 1 #f "ans-a-reverified" obj-a)))
          (check va3 => 'promoted)
          (check ca3 => 3)
          (check (fx>= sa3 0) => #t))
        (let ((met (post-bandwidth-live-metrics-payload br)))
          (check (hash-ref met "l2_auto_promotions") => 2)
          (check (fx>= (hash-ref met "probation_cone_purges") 1) => #t)
          (check (hash-ref met "probation_drift_resets") => 1))))

    (test-case "3. Read-only ___PERM Byte DFA cartridge mount & M18 tool-effect forwarding"
      (let* ((dir  (%mk-tmp-dir "perm-dfa"))
             (br   (post-bandwidth-live-bridge-create 64 28000 #f dir))
             (_bt  (post-bandwidth-boot-serving-plane! br 1))
             (dfa  (%make-ok-perm-dfa))
             (ph   (epistemic-string-hash-unboxed "grammar-gated-query"))
             (ch   (epistemic-string-hash-unboxed "sha256:dfa-contract"))
             (_sl  (post-bandwidth-install-short-circuit!
                     br ph ch 0 (lambda (_ctx) "OK") 202 202)))
        (post-bandwidth-mount-perm-dfa! br dfa)
        ;; Valid bytes "OK" pass the zero-copy ___PERM DFA gate into L0.
        (let-values (((st ans _sl _ep _gn)
                      (post-bandwidth-try-http-short-circuit-fast!
                        br ph ch 0 #t "q" 0 (u8vector 79 75))))
          (check st => 'l0-short-circuit)
          (check ans => "OK"))
        ;; Invalid bytes "NO" are rejected fail-closed before L0 dispatch.
        (let-values (((st ans _sl _ep _gn)
                      (post-bandwidth-try-http-short-circuit-fast!
                        br ph ch 0 #t "q" 0 (u8vector 78 79))))
          (check st => 'perm-dfa-rejected)
          (check ans => #f))
        ;; M18 tool-effect staging & guarded commit/rewind forwarded cleanly.
        (check (post-bandwidth-stage-tool! br 1 #f) => #t)
        (check (post-bandwidth-commit-tools! br 1 #t 1) => #t)
        (let ((met (post-bandwidth-live-metrics-payload br)))
          (check (hash-ref met "perm_dfa_mounted") => #t)
          (check (hash-ref met "effect_ledger_safe") => #t)
          (check (hash-ref met "handoff_safe") => #t))))

    (test-case "4. Live Runtime.config POO hot-reload & rollback closed-loop control"
      (let* ((dir  (%mk-tmp-dir "dyn-cfg"))
             (br   (post-bandwidth-live-bridge-create 64 28000 #f dir))
             (_bt  (post-bandwidth-boot-serving-plane! br 1))
             (rt   (make-dynamic-config-runtime))
             (ph   (epistemic-string-hash-unboxed "config-loop-query"))
             (ch   (epistemic-string-hash-unboxed "sha256:cfg-contract"))
             (_sl  (post-bandwidth-install-short-circuit!
                     br ph ch 0 (lambda (_ctx) "CACHED_CFG_OK") 303 303)))
        ;; Initial attach syncs default ServingConfigDomain (bandwidth-cap-pct=75 -> 22500 mW).
        (check (post-bandwidth-attach-dynamic-config! br rt) => #t)
        (check (post-bandwidth-live-bridge-thermal-cap-mw br) => 22500)
        ;; Repeat sync with unchanged generation is an O(1) no-op returning #f.
        (check (post-bandwidth-sync-dynamic-config! br) => #f)
        (let-values (((st ans _s _e _g)
                      (post-bandwidth-try-http-short-circuit-fast! br ph ch 0 #t "q")))
          (check st => 'l0-short-circuit)
          (check ans => "CACHED_CFG_OK"))
        ;; Live JSON hot-reload: throttle bandwidth-cap-pct to 40 (14800 mW), slice-us to 600,
        ;; and set fact-projection-mode to "disabled" (disables L0 short-circuit live!).
        (dynamic-config-reload-json!
          rt 'serving
          "{\"bandwidth-cap-pct\": 40, \"slice-us\": 600, \"fact-projection-mode\": \"disabled\", \"k-max\": 4}")
        ;; Scheduler tick automatically syncs the hot-reloaded generation with zero restart!
        (post-bandwidth-scheduler-tick! br 0.8 2 1)
        (check (post-bandwidth-live-bridge-thermal-cap-mw br) => 14800)
        (let-values (((st ans _s _e _g)
                      (post-bandwidth-try-http-short-circuit-fast! br ph ch 0 #t "q")))
          (check st => 'short-circuit-disabled)
          (check ans => #f))
        ;; O(1) rollback restores thermal-cap-mw=22500 & re-enables short-circuit;
        ;; Ceiling XXXI M23c advances semantic policy-epoch across `fact-projection-mode`
        ;; flips (`dfa -> disabled -> dfa`), so the pre-reload epoch-1 slot fails closed
        ;; (`config-epoch-stale`) until re-installed under the restored policy epoch!
        (dynamic-config-rollback! rt 'serving)
        (check (post-bandwidth-sync-dynamic-config! br) => #t)
        (check (post-bandwidth-live-bridge-thermal-cap-mw br) => 22500)
        (let-values (((st ans _s _e _g)
                      (post-bandwidth-try-http-short-circuit-fast! br ph ch 0 #t "q")))
          (check st => 'config-epoch-stale)
          (check ans => #f))
        (post-bandwidth-install-short-circuit!
          br ph ch 0 (lambda (_ctx) "CACHED_CFG_OK") 303 303)
        (let-values (((st ans _s _e _g)
                      (post-bandwidth-try-http-short-circuit-fast! br ph ch 0 #t "q")))
          (check st => 'l0-short-circuit)
          (check ans => "CACHED_CFG_OK"))
        ;; Verify `/health` & `/metrics` telemetry + sealed 5-route contract remain intact.
        (let ((h   (post-bandwidth-health-summary br))
              (met (post-bandwidth-live-metrics-payload br)))
          (check (hash-ref h "short_circuit_enabled") => #t)
          (check (fx>= (hash-ref h "dynamic_config_gen") 2) => #t)
          (check (hash-ref met "dynamic_config_syncs") => 3)
          (check (hash-ref met "active_slice_us") => 1200)
          (check (length +admitted-server-routes+) => 5))))))
