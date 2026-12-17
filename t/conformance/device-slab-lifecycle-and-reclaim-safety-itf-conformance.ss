;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/device_slab_lifecycle_and_reclaim_safety_spec.qnt` and
;;; Lean `BackwardSearch` attack trace
;;; `dev/proofs/attacks/device-slab-lifecycle-and-reclaim-safety-attack.json`
;;; directly to REAL production module
;;; `runtime/wavefront/features/device-slab/objects.ss`.

(import :std/sync/atomic
        (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        (only-in :clan/poo/object .o .mix)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-join!)
        :tao3k/kontinuum/runtime/wavefront/features/device-slab/types
        :tao3k/kontinuum/runtime/wavefront/features/device-slab/objects)

(include "itf-harness.ss")

(def (assert-false! lbl v) (assert-true! lbl (not v)))

(def (jstr st key)
  (let ((v (jref st key)))
    (if (string? v) v "")))

(def (jbool st key)
  (let ((v (jref st key)))
    (if (boolean? v) v #f)))

(def (replay-backward-attack-trace! root)
  (let* ((slab    (create-device-slab 77 128))
         (recl    0)
         (uaf     0)
         (steps   (jlist (jref root "steps"))))
    (for-each
      (lambda (step)
        (let* ((st      (jref step "state"))
               (act     (jstr step "action"))
               (c-recl  (jbool st "reclaimed"))
               (c-uaf   (jint (jref st "uafViolations"))))
          (cond
           ((string=? act "alloc-slice")
            (let-values (((sl ok?) (device-slab-alloc! slab 32)))
              (assert-true! 'attack-alloc-ok ok?)
              (assert-true! 'attack-slice-valid (device-slab-slice-valid? slab sl))))
           (else
            (let ((ok? (device-slab-reclaim-backing! slab (lambda (_bid) (set! recl (fx+ recl 1))))))
              (when (and ok? (fx> (cdr (assq 'live-slices (device-slab-stats slab))) 0))
                (set! uaf (fx+ uaf 1))))))
          (assert-eq! 'attack-reclaimed (cdr (assq 'reclaimed? (device-slab-stats slab))) c-recl)
          (assert-eq! 'attack-zero-uaf uaf c-uaf)))
      steps)))

(def (replay-itf-trace! path)
  (let* ((raw  (read-file-string path))
         (root (json->alist (call-with-input-string raw read-json)))
         (sch  (let ((p (assoc "schema" root))) (and p (cdr p)))))
    (if (equal? sch "leanpoo.attack-trace.v1")
      (replay-backward-attack-trace! root)
      (let ((slab      (create-device-slab 91 128 1 (.mix (.o align-bytes: 16) DeviceSlabPolicyBase.)))
            (live-list '())
            (recl-cnt  0)
            (rst-cnt   0)
            (states    (jlist (jref root "states"))))
        (for-each
          (lambda (st)
            (let ((act    (jstr st "lastAction"))
                  (req    (jint (jref st "lastReq")))
                  (q-cur  (jint (jref st "cursor")))
                  (q-live (jint (jref st "liveSlices")))
                  (q-gen  (jint (jref st "gen")))
                  (q-rec  (jbool st "reclaimed"))
                  (q-rc   (jint (jref st "reclaimCalls")))
                  (q-rst  (jint (jref st "resets")))
                  (q-uaf  (jint (jref st "uafViolations")))
                  (q-dbl  (jint (jref st "doubleReclaimViolations")))
                  (q-bnd  (jint (jref st "boundsViolations"))))
              (cond
               ((string=? act "init") (void))
               ((string=? act "alloc-slice")
                (let-values (((sl ok?) (device-slab-alloc! slab req)))
                  (when ok?
                    (set! live-list (cons sl live-list)))))
               ((string=? act "retire-slice")
                (when (pair? live-list)
                  (let ((sl (car live-list)))
                    (assert-true! 'itf-retire-ok (device-slab-retire-slice! slab sl))
                    (assert-false! 'itf-double-retire-blocked (device-slab-retire-slice! slab sl))
                    (set! live-list (cdr live-list)))))
               ((string=? act "reset-quiesced")
                (when (device-slab-reset-if-quiesced! slab)
                  (set! rst-cnt (fx+ rst-cnt 1))))
               ((string=? act "reclaim-backing")
                (device-slab-reclaim-backing! slab (lambda (_bid) (set! recl-cnt (fx+ recl-cnt 1))))))
              (let ((s (device-slab-stats slab)))
                (assert-eq! 'itf-cursor (cdr (assq 'cursor s)) q-cur)
                (assert-eq! 'itf-live (cdr (assq 'live-slices s)) q-live)
                (assert-eq! 'itf-gen (cdr (assq 'gen s)) q-gen)
                (assert-eq! 'itf-reclaimed (cdr (assq 'reclaimed? s)) q-rec)
                (assert-eq! 'itf-reclaim-calls recl-cnt q-rc)
                (assert-eq! 'itf-resets rst-cnt q-rst)
                (assert-eq! 'itf-zero-uaf 0 q-uaf)
                (assert-eq! 'itf-zero-dbl 0 q-dbl)
                (assert-eq! 'itf-zero-bnd 0 q-bnd))))
          states)))))

(def (probe-boundary-device-slab!)
  ;; 1. Alignment & policy generics
  (assert-eq! 'align-le-1 (slab-align-up 13 1) 13)
  (assert-eq! 'align-0    (slab-align-up 0 16) 0)
  (assert-eq! 'align-1    (slab-align-up 1 16) 16)
  (assert-eq! 'align-16   (slab-align-up 16 16) 16)
  (assert-eq! 'align-17   (slab-align-up 17 16) 32)
  (assert-true! 'policy-align-pos (fx> (device-slab-policy-align DeviceSlabPolicyBase.) 0))
  (assert-true! 'policy-init-pos  (fx> (device-slab-policy-initial-bytes DeviceSlabPolicyBase.) 0))

  ;; 2. Negative capacity clamped to 0, non-positive req rejected, overflow rejected
  (let ((zero-slab (create-device-slab 1 -50)))
    (assert-eq! 'neg-cap-clamped (cdr (assq 'capacity (device-slab-stats zero-slab))) 0)
    (let-values (((sl ok?) (device-slab-alloc! zero-slab 16)))
      (assert-false! 'zero-cap-alloc-blocked ok?)
      (assert-false! 'zero-cap-slice-false sl)))

  ;; 3. Disjointness, foreign-slab rejection, stale generation rejection, quiesced reset & exact-once reclaim
  (let ((s1 (create-device-slab 101 1024))
        (s2 (create-device-slab 102 1024))
        (neg-bid-slab (create-device-slab -1 64))
        (recl-log '()))
    (let-values (((sl0 ok0) (device-slab-alloc! s1 0)))
      (assert-false! 'zero-req-blocked ok0)
      (assert-false! 'zero-req-false sl0))
    (let-values (((sl1 ok1) (device-slab-alloc! s1 20))
                 ((sl2 ok2) (device-slab-alloc! s1 40)))
      (assert-true! 'alloc-1-ok ok1)
      (assert-true! 'alloc-2-ok ok2)
      ;; Disjointness: sl1=[0,20), aligned next off = align(20, align) >= 20
      (assert-true! 'slices-disjoint
                    (fx>= (device-slab-slice-offset sl2)
                          (fx+ (device-slab-slice-offset sl1) (device-slab-slice-size sl1))))
      ;; Foreign slab rejects sl1
      (assert-false! 'foreign-valid-false (device-slab-slice-valid? s2 sl1))
      (assert-false! 'foreign-retire-false (device-slab-retire-slice! s2 sl1))
      ;; Reset & reclaim blocked while live slices > 0
      (assert-false! 'reset-while-live-blocked (device-slab-reset-if-quiesced! s1))
      (assert-false! 'reclaim-while-live-blocked
                     (device-slab-reclaim-backing! s1 (lambda (b) (set! recl-log (cons b recl-log)))))
      (assert-eq! 'reclaim-not-invoked-live recl-log '())
      ;; Retire both, check retired-bytes, reset, verify stale gen rejected
      (assert-true!  'retire-1 (device-slab-retire-slice! s1 sl1))
      (assert-false! 'retire-1-dup (device-slab-retire-slice! s1 sl1))
      (assert-false! 'sl1-invalid-after-retire (device-slab-slice-valid? s1 sl1))
      (assert-true!  'retire-2 (device-slab-retire-slice! s1 sl2))
      (assert-eq! 'retired-bytes-exact (cdr (assq 'retired-bytes (device-slab-stats s1))) 60)
      (assert-true! 'reset-quiesced-ok (device-slab-reset-if-quiesced! s1))
      (assert-eq! 'gen-bumped-to-2 (cdr (assq 'gen (device-slab-stats s1))) 2)
      (assert-eq! 'cursor-reset-0  (cdr (assq 'cursor (device-slab-stats s1))) 0)
      (assert-eq! 'retired-reset-0 (cdr (assq 'retired-bytes (device-slab-stats s1))) 0)
      ;; Exact-once reclaim invokes callback once with bid=101; second call & post-reclaim alloc/reset fail
      (assert-true!  'reclaim-once (device-slab-reclaim-backing! s1 (lambda (b) (set! recl-log (cons b recl-log)))))
      (assert-false! 'reclaim-twice-blocked (device-slab-reclaim-backing! s1 (lambda (b) (set! recl-log (cons b recl-log)))))
      (assert-eq! 'reclaim-exact-once-bid recl-log '(101))
      (assert-false! 'reset-after-reclaim-blocked (device-slab-reset-if-quiesced! s1))
      (let-values (((sl3 ok3) (device-slab-alloc! s1 16)))
        (assert-false! 'alloc-after-reclaim-blocked ok3)
        (assert-false! 'alloc-after-reclaim-false sl3)))
    ;; Negative backing-buf-id skips reclaim callback safely
    (let ((called? #f))
      (assert-true! 'neg-bid-reclaim-ok
                    (device-slab-reclaim-backing! neg-bid-slab (lambda (_b) (set! called? #t))))
      (assert-false! 'neg-bid-skips-callback called?))))

(def (probe-concurrency-8thread-slab-storm!)
  (let* ((slab    (create-device-slab 555 (* 64 1024)))
         (recl-n  (make-atomic-fxbox 0))
         (ok-n    (make-atomic-fxbox 0))
         (workers
          (let lp ((tid 0) (acc '()))
            (if (fx>= tid 8)
              acc
              (lp (fx+ tid 1)
                  (cons
                    (spawn
                      (lambda ()
                        (let step ((k 0))
                          (when (fx< k 16)
                            (let-values (((sl ok?) (device-slab-alloc! slab 32)))
                              (when ok?
                                (atomic-fxbox-fetch-add! ok-n 1 (memory-order acquire-release))
                                (assert-true! 'storm-retire-once (device-slab-retire-slice! slab sl))
                                (assert-false! 'storm-retire-dup (device-slab-retire-slice! slab sl))))
                            (step (fx+ k 1))))))
                    acc))))))
    (for-each host-thread-join! workers)
    (assert-eq! 'storm-128-allocs (atomic-fxbox-ref ok-n (memory-order acquire)) 128)
    (assert-eq! 'storm-zero-live  (cdr (assq 'live-slices (device-slab-stats slab))) 0)
    ;; 8-thread concurrent reclaim storm -> callback runs strictly ONCE & may call device-slab-stats without deadlock!
    (let ((reclaimers
           (let lp ((tid 0) (acc '()))
             (if (fx>= tid 8)
               acc
               (lp (fx+ tid 1)
                   (cons
                     (spawn
                       (lambda ()
                         (device-slab-reclaim-backing!
                           slab
                           (lambda (_bid)
                             (device-slab-stats slab)
                             (atomic-fxbox-fetch-add! recl-n 1 (memory-order acquire-release))))))
                     acc))))))
      (for-each host-thread-join! reclaimers)
      (assert-eq! 'storm-exact-once-reclaim (atomic-fxbox-ref recl-n (memory-order acquire)) 1))))

(def (main . args)
  (when (null? args)
    (error "usage: gxi device-slab-lifecycle-and-reclaim-safety-itf-conformance.ss <itf.json> ..."))
  (for-each replay-itf-trace! args)
  (probe-boundary-device-slab!)
  ;; Deep-hunt check: default policy alignment >= 64 (kills fxmax->fxmin L64)
  (let ((s-def (create-device-slab 777 4096)))
    (device-slab-alloc! s-def 1)
    (device-slab-alloc! s-def 1)
    (assert-true! 'default-align-gte-64 (fx>= (cdr (assq 'cursor (device-slab-stats s-def))) 64)))
  (emit-refute-probe! "boundary" "device-slab-lifecycle-and-reclaim-safety:alignment-generation-and-reclaim-bounds")
  (probe-concurrency-8thread-slab-storm!)
  (emit-refute-probe! "concurrency" "device-slab-lifecycle-and-reclaim-safety:concurrent-8thread-alloc-retire-reclaim-storm"))
