;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF + Attack-Replay + Boundary + 8-Thread Concurrency Oracle
;;; binding `dev/proofs/quint/hybrid_ssm_config_and_slab_safety_spec.qnt` to
;;; REAL `models/hybrid-ssm/objects.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json json->alist)
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/models/hybrid-ssm/types
        :tao3k/kontinuum/models/hybrid-ssm/objects)

(include "itf-harness.ss")

(def (itf-int x) (jint x))
(def (jstr st key) (let ((v (jref st key))) (if (string? v) v "")))

(def (throws? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def (make-schedule n-ssm n-gqa)
  (string-append (make-string n-ssm #\S) (make-string n-gqa #\A)))

(def (replay-one-itf-trace! path)
  (let* ((doc (call-with-input-string (read-file-string path) read-json)))
    (if (equal? (jstr doc "schema") "leanpoo.attack-trace.v1")
      (run-attack-doc! doc)
      (let ((states (jlist (jref doc "states"))))
        (assert-true! 'non-empty-states (and (list? states) (pair? states)))
        (for-each
          (lambda (st)
            (let* ((ns (itf-int (jref st "ssmLayers")))
                   (ng (itf-int (jref st "gqaLayers")))
                   (dc (itf-int (jref st "convKernel")))
                   (q-sb (itf-int (jref st "snapshotBytes")))
                   (q-slab (itf-int (jref st "slabBytes")))
                   (unsafe? (eq? (jref st "unsafeAlloc") #t))
                   (sched (make-schedule ns ng))
                   (cfg (build-deltanet-ssm-config 4 64 64 dc sched))
                   (sb (ssm-snapshot-bytes cfg))
                   (slab-f32 (hybrid-slab-bytes cfg 128 4 'f32)))
              (assert-eq! 'itf-not-unsafe unsafe? #f)
              (assert-eq! 'itf-sched-valid (valid-layer-schedule? sched) #t)
              (assert-eq! 'itf-q-sb-aligned (modulo q-sb 64) 0)
              (assert-eq! 'itf-q-slab-aligned (modulo q-slab 64) 0)
              (assert-eq! 'itf-real-sb-aligned (modulo sb 64) 0)
              (assert-eq! 'itf-real-slab-aligned (modulo slab-f32 64) 0)
              (assert-eq! 'itf-real-slab-exact slab-f32 (+ (* ns sb) (* ng 4096)))))
          states)))))

(def (run-boundary-probes!)
  ;; 1. POO Mixin slots
  (assert-eq! 'dn-kind (.@ GatedDeltaNetSpec. attention-kind) 'deltanet)
  (assert-eq! 'dn-state (.@ GatedDeltaNetSpec. state-kind) 'ssm-snapshot)
  (assert-eq! 'hg-qk (.@ HybridDeltaNetGQASpec. has-qk-norm?) #t)
  (assert-eq! 'hm-kind (.@ HybridDeltaNetMoESpec. attention-kind) 'hybrid-deltanet)
  (assert-eq! 'hm-moe (.@ HybridDeltaNetMoESpec. moe-routing-kind) 'sigmoid-bias)

  ;; 2. Schedule validation
  (assert-eq! 'sched-ok-mixed (valid-layer-schedule? "SsAa") #t)
  (assert-eq! 'sched-ok-all-s (valid-layer-schedule? "SSS") #t)
  (assert-eq! 'sched-bad-empty (valid-layer-schedule? "") #f)
  (assert-eq! 'sched-bad-no-s (valid-layer-schedule? "AAAA") #f)
  (assert-eq! 'sched-bad-char (valid-layer-schedule? "SSX") #f)

  ;; 3. build-deltanet-ssm-config fail-closed
  (assert-true! 'bad-heads (throws? (lambda () (build-deltanet-ssm-config 0 64 64 4 "SSSA"))))
  (assert-true! 'bad-dk (throws? (lambda () (build-deltanet-ssm-config 4 0 64 4 "SSSA"))))
  (assert-true! 'bad-dv (throws? (lambda () (build-deltanet-ssm-config 4 64 0 4 "SSSA"))))
  (assert-true! 'bad-dc (throws? (lambda () (build-deltanet-ssm-config 4 64 64 1 "SSSA"))))
  (assert-true! 'bad-sched (throws? (lambda () (build-deltanet-ssm-config 4 64 64 4 "AAAA"))))

  ;; 4. Exact byte formulas for f32, f16, bf16, q8_0, and hardened fail-closed zeros
  (let* ((cfg (build-deltanet-ssm-config 4 64 64 4 "SSSA"))
         (cfg-s (build-deltanet-ssm-config 4 64 64 4 "SSS"))
         (sb (ssm-snapshot-bytes cfg))
         ;; d_qkv = 2*4*64 + 4*64 = 768; conv = 3*768 = 2304; state = 4*64*64 = 16384;
         ;; bytes = (2304 + 16384) * 4 = 74752 (already 64B aligned: 74752 = 1168 * 64)
         (expected-sb 74752))
    (assert-eq! 'sb-exact sb expected-sb)
    ;; f32: 2*128*4 = 1024 B/tok -> 4 toks = 4096 B
    (assert-eq! 'slab-f32 (hybrid-slab-bytes cfg 128 4 'f32) (+ (* 3 expected-sb) 4096))
    ;; f16 & bf16: 2*128*2 = 512 B/tok -> 4 toks = 2048 B
    (assert-eq! 'slab-f16 (hybrid-slab-bytes cfg 128 4 'f16) (+ (* 3 expected-sb) 2048))
    (assert-eq! 'slab-bf16 (hybrid-slab-bytes cfg 128 4 'bf16) (+ (* 3 expected-sb) 2048))
    ;; q8_0: 2*128 + 4*(128/32) = 272 B/tok -> 4 toks = 1088 B (64B aligned: 17 * 64 = 1088)
    (assert-eq! 'slab-q8 (hybrid-slab-bytes cfg 128 4 'q8_0) (+ (* 3 expected-sb) 1088))
    ;; q8_0 non-multiple-of-32 kv-dim -> fail closed 0
    (assert-eq! 'slab-q8-unaligned (hybrid-slab-bytes cfg 100 4 'q8_0) 0)
    ;; Hardened: unknown dtype -> fail closed 0!
    (assert-eq! 'slab-unknown-dtype (hybrid-slab-bytes cfg 128 4 'bogus_dtype) 0)
    ;; Hardened: all-SSM schedule with invalid kv-dim or tokens-per-block -> fail closed 0!
    (assert-eq! 'slab-all-s-bad-kv (hybrid-slab-bytes cfg-s -64 4 'f16) 0)
    (assert-eq! 'slab-all-s-bad-tok (hybrid-slab-bytes cfg-s 128 0 'f16) 0)
    (assert-eq! 'slab-all-s-bad-dt (hybrid-slab-bytes cfg-s 128 4 'bogus) 0)
    ;; Hardened: hand-constructed corrupt deltanet-ssm-config (conv-kernel = 0 or bad schedule) -> fail closed 0!
    (let ((corrupt-dc (make-deltanet-ssm-config 4 64 64 0 "SSSA"))
          (corrupt-sc (make-deltanet-ssm-config 4 64 64 4 "SSX")))
      (assert-eq! 'corrupt-dc-snap (ssm-snapshot-bytes corrupt-dc) 0)
      (assert-eq! 'corrupt-dc-slab (hybrid-slab-bytes corrupt-dc 128 4 'f16) 0)
      (assert-eq! 'corrupt-sc-slab (hybrid-slab-bytes corrupt-sc 128 4 'f16) 0)))
  (emit-refute-probe! "boundary" "hybrid-ssm-config-and-slab-safety:alignment-dtype-and-conv-bounds"))

(def (run-concurrency-probes!)
  (let* ((cfg (build-deltanet-ssm-config 4 64 64 4 "SSSA"))
         (expected (+ (* 3 74752) 1088))
         (threads
          (let lp ((i 0) (acc '()))
            (if (fx>= i 8)
              acc
              (lp (fx+ i 1)
                  (cons
                    (spawn
                      (lambda ()
                        (let jlp ((j 0))
                          (when (fx< j 50)
                            (assert-eq! 'conc-slab (hybrid-slab-bytes cfg 128 4 'q8_0) expected)
                            (assert-eq! 'conc-bad-dt (hybrid-slab-bytes cfg 128 4 'invalid) 0)
                            (jlp (fx+ j 1))))))
                    acc))))))
    (for-each thread-join! threads))
  (emit-refute-probe! "concurrency" "hybrid-ssm-config-and-slab-safety:concurrent-8thread-slab-layout-storm"))

(def (run-attack-doc! doc)
  (let ((steps (jlist (jref doc "steps"))))
    (for-each
      (lambda (step)
        (let* ((st (jref step "state"))
               (dc (itf-int (jref st "convKernel")))
               (unsafe? (eq? (jref st "unsafeAlloc") #t)))
          (when (or unsafe? (fx< dc 2))
            (let* ((cfg (build-deltanet-ssm-config 4 64 64 4 "SSSA"))
                   (cfg-s (build-deltanet-ssm-config 4 64 64 4 "SSS"))
                   (bad-cfg (make-deltanet-ssm-config 4 64 64 0 "SSSA")))
              (when (and (fx= (hybrid-slab-bytes cfg 128 4 'bogus_dtype) 0)
                         (fx= (hybrid-slab-bytes cfg-s -64 -4 'f16) 0)
                         (fx= (ssm-snapshot-bytes bad-cfg) 0))
                (emit-refute-probe! "backward-refute" "hybrid-ssm-config-and-slab-safety:attack:unknown-dtype-or-negative-conv-underalloc")
                (displayln "CONFORMANCE-ATTACK-REJECTED dc=" dc)
                (exit 1))))))
      steps)
    (displayln "CONFORMANCE-ATTACK-UNEXPECTED-ACCEPT")
    (exit 0)))

(def (run-attack-trace! path)
  (run-attack-doc! (call-with-input-string (read-file-string path) read-json)))

(def (main . args)
  (cond
   ((and (pair? args) (equal? (car args) "--attack-trace") (pair? (cdr args)))
    (run-attack-trace! (cadr args)))
   ((and (pair? args) (equal? (car args) "--batch-traces") (pair? (cdr args)))
    (for-each replay-one-itf-trace! (cdr args))
    (run-boundary-probes!)
    (run-concurrency-probes!)
    (displayln "CONFORMANCE-OK"))
   ((pair? args)
    (for-each replay-one-itf-trace! args)
    (run-boundary-probes!)
    (run-concurrency-probes!)
    (displayln "CONFORMANCE-OK"))
   (else
    (displayln "Usage: gxi hybrid-ssm-config-and-slab-safety-itf-conformance.ss <trace.itf.json>")
    (exit 2))))
