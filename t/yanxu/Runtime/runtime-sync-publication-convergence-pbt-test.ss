;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.SyncPublication
;;; Feature:   RuntimeSyncPublicationConvergenceTest
;;;
;;; Fast zero-GPU `Std.Testing` Property-Based Testing, O-const Complexity,
;;; Microbenchmark & Escape-Safety Suite verifying runtime-wide zero-raw-mutex
;;; convergence and atomic publication (`REQ-RSPC-1..6`):
;;;   - Wait-free acquire/release `active-substrate-caps` stability and O-const
;;;     read latency (`runtime/substrate-actuators/substrate-bridge.ss`).
;;;   - Wait-free monotonic `atomic-fxbox` temp-file sequence allocation and
;;;     atomic dual-slot poison-immune checkpoint rotation
;;;     (`runtime/emmu-kv/durable-checkpoint-codec.ss`, `durable-streaming-checkpoint.ss`).
;;;   - Native `:std/sync/mutex-guard` (`with-owned-mutex-wait`) exception and
;;;     non-local `call/cc` continuation-escape lock release with zero deadlock
;;;     (`runtime/recurrent-state/objects.ss` and EMMU registries).

(export RuntimeSyncPublicationSpec.
        runtime-sync-publication-convergence-pbt-test
        runtime-sync-publication-extra-unit-test)

(import :std/test
        :std/sync/mutex-guard
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/recurrent-state/objects
        :tao3k/kontinuum/runtime/emmu-kv/durable-checkpoint-codec
        :tao3k/kontinuum/runtime/emmu-kv/durable-streaming-checkpoint)

(def (%make-temp-dir tag)
  (let ((d (string-append "/tmp/kont-rspc-" tag "-"
                          (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000000)))))))
    (create-directory* d)
    d))

(def %sample-geom-alist
  '((n-layers . 32) (n-experts . 8) (hidden-dim . 2048)
    (shffn . 1024) (sffn . 512) (vocab-size . 32000)
    (top-k . 2) (n-hot . 2) (cand-count . 4)))

(def %sample-escape-alist
  '((cand-elide . 1) (cand-jf . 0) (verified-ms? . #t) (delta-ready? . #t)))

(def (%make-sample-record sid tenant epoch seq now-ms geom)
  (make-DurableCheckpointRecord
    sid
    tenant
    (compute-dsc-session-key-hash sid)
    epoch
    64
    seq
    16
    4096
    now-ms
    +dsc-default-ttl-ms+
    #f
    #t
    geom
    ""))

(.def (RuntimeSyncPublicationEngine. @ [AlgorithmEngineBase.])
  feature-name: 'runtime-sync-publication-convergence
  execute: (lambda (_input)
             (substrate-caps-valid? (active-substrate-caps))))

(define-algorithm-spec RuntimeSyncPublicationSpec. [AlgorithmVerificationSpec.]
  (engine: RuntimeSyncPublicationEngine.)
  (feature: 'runtime-sync-publication-convergence)

  (properties
    (property "wait-free-substrate-caps-stable-and-valid"
      (spec)
      (trials: 32)
      (seed: 651)
      ((n (gen-fixnum-range 1 12)))
      (let ((first-caps (active-substrate-caps)))
        (and (substrate-caps? first-caps)
             (substrate-caps-valid? first-caps)
             (fx= (substrate-caps-policy-bits first-caps) 0)
             (let lp ((i 0))
               (if (fx>= i n)
                 #t
                 (and (eq? (active-substrate-caps) first-caps)
                      (lp (fx+ i 1))))))))

    (property "owned-mutex-guard-releases-on-exception-and-continuation-escape"
      (spec)
      (trials: 32)
      (seed: 652)
      ((kind (gen-fixnum-range 0 1))
       (val  (gen-fixnum-range 1 999)))
      (let ((mu (make-mutex 'rspc-pbt-escape)))
        (if (fx= kind 0)
          (with-catch
            (lambda (_e) #t)
            (lambda ()
              (with-owned-mutex-wait mu
                (error "intentional-probe-exception"))))
          (call/cc
            (lambda (escape)
              (with-owned-mutex-wait mu
                (escape 'escaped-via-continuation)))))
        ;; Re-acquiring immediately proves zero abandoned mutex after either exit path.
        (fx= (with-owned-mutex-wait mu val) val)))

    (property "atomic-checkpoint-write-and-dual-slot-recovery-roundtrip"
      (spec)
      (trials: 16)
      (seed: 653)
      ((tenant (gen-fixnum-range 1 32))
       (seq    (gen-fixnum-range 1 32)))
      (let* ((dir   (%make-temp-dir (string-append "rt-" (number->string tenant) "-" (number->string seq))))
             (store (make-durable-checkpoint-store dir))
             (sid   (string-append "sess-" (number->string tenant) "-" (number->string seq)))
             (geom  (compute-dsc-geometry-digest 32 8 2048 1024 512 32000 2))
             (now   (dsc-now-ms))
             (rec   (%make-sample-record sid tenant 1 seq now geom)))
        (let-values (((ok1 code1 _al1) (persist-durable-checkpoint! store rec %sample-geom-alist %sample-escape-alist)))
          (let-values (((ok2 code2 al2)
                        (recover-durable-checkpoint! store sid tenant geom seq now-ms: (+ now 5))))
            (and ok1 (fx= code1 200)
                 ok2 (fx= code2 200)
                 (eq? (cdr (assoc 'origin al2)) 'primary)))))))

  (complexity
    (law "wait-free-substrate-caps-hotpath-o-const"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (_n)
        (active-substrate-caps)
        'ready)
      (op: (_st _sz)
        (substrate-caps-valid? (active-substrate-caps)))))

  (benchmarks
    (benchmark "wait-free-substrate-caps-acquire-read"
      (spec)
      (iters: 2000)
      (warmup: 100)
      (samples: 3)
      (setup: ()
        (active-substrate-caps)
        'ready)
      (op: (_st)
        (active-substrate-caps)))))

(define-algorithm-test-suite runtime-sync-publication-convergence-pbt-test
  "Runtime.SyncPublication Zero-Raw-Mutex & Atomic Publication PBT (REQ-RSPC-1..6)"
  RuntimeSyncPublicationSpec.)

(def runtime-sync-publication-extra-unit-test
  (test-suite "RuntimeSyncPublicationConvergence: Escape Safety, Atomic Codec & Poison Immunity"
    (test-case "REQ-RSPC-2 & 3: Poison-immune dual-slot rotation preserves verified .prev after primary tamper"
      (let* ((dir   (%make-temp-dir "poison"))
             (store (make-durable-checkpoint-store dir))
             (sid   "sess-poison-guard")
             (geom  (compute-dsc-geometry-digest 32 8 2048 1024 512 32000 2))
             (now   (dsc-now-ms))
             (r1    (%make-sample-record sid 7 1 10 now geom))
             (r2    (%make-sample-record sid 7 2 20 (+ now 10) geom))
             (r3    (%make-sample-record sid 7 3 30 (+ now 20) geom)))
        (let-values (((ok1 _c1 _a1) (persist-durable-checkpoint! store r1 %sample-geom-alist %sample-escape-alist)))
          (check ok1 => #t))
        (let-values (((ok2 _c2 a2) (persist-durable-checkpoint! store r2 %sample-geom-alist %sample-escape-alist)))
          (check ok2 => #t)
          (check (cdr (assoc 'rotated-to-prev? a2)) => #t))
        (dsc-write-atomic-string! (durable-checkpoint-primary-path store sid) "{\"corrupt\":true}")
        (let-values (((ok3 _c3 a3) (persist-durable-checkpoint! store r3 %sample-geom-alist %sample-escape-alist)))
          (check ok3 => #t)
          (check (cdr (assoc 'rotation-action a3)) => 'skip-poisoned)
          (check (cdr (assoc 'rotated-to-prev? a3)) => #f))
        (dsc-write-atomic-string! (durable-checkpoint-primary-path store sid) "{\"corrupt\":again}")
        (let-values (((ok-rec code-rec al-rec)
                      (recover-durable-checkpoint! store sid 7 geom 10 now-ms: (+ now 30))))
          (check ok-rec => #t)
          (check code-rec => 200)
          (check (cdr (assoc 'origin al-rec)) => 'previous))))

    (test-case "REQ-RSPC-4: Recurrent-state PagedKVState & kv-pool operations run cleanly under native with-owned-mutex-wait"
      (let* ((pool (create-kv-pool 16))
             (st0  (make-initial-state pool PagedKVState.))
             (st1  (state-append-token st0 "tok-alpha"))
             (blks (state-block-ids st1)))
        (check (pair? blks) => #t)
        (check (kv-pool-hbm-used pool) => 1)
        (check (kv-pool-block-tier pool (car blks)) => 'hbm)
        (kv-pool-set-tier! pool (car blks) 'dram)
        (check (kv-pool-block-tier pool (car blks)) => 'dram)
        (check (kv-pool-hbm-used pool) => 0)
        (state-reclaim! st1)
        (check (kv-pool-hbm-used pool) => 0)))))
