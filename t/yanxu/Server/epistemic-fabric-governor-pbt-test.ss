;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Std.Testing PBT, O(1) Complexity Law, Hot-Path Benchmark,
;;; True-SMP Concurrent Contention Stress & Twelve-Engine Backbone Closure
;;; Suite for `EpistemicFabricGovernorEngine.` (`+epistemic-fabric-governor`).

(import :std/test
        :std/sync/atomic
        :std/sync/completion
        :std/sync/concurrent
        :std/sync/threads
        :std/ensemble/network
        (only-in :clan/poo/object .@ .o .cc)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/epistemic-governor
        :tao3k/kontinuum/std/algorithms/epistemic-fabric-governor
        :tao3k/kontinuum/profiles/inference/qwen-moe
        :tao3k/kontinuum/server/actor-protocol/ensemble-peer-tx
        :tao3k/kontinuum/server/actor-protocol/epistemic-mmu-coordinator
        :tao3k/kontinuum/server/actor-protocol/epistemic-mmu-policy
        :tao3k/kontinuum/server/actor-protocol/epistemic-mmu-frame
        :tao3k/kontinuum/server/epistemic-plane/epistemic-execution-backbone)

(export epistemic-fabric-governor-core-spec-test
        epistemic-fabric-governor-pbt-test)

(def +efg-test-master-secret+
  (string->utf8 "kontinuum-epistemic-fabric-test-master-secret-32b"))

(def (%make-u8-filled (len : :fixnum) (val : :fixnum)) => :u8vector
  (make-u8vector len (fxand val #xFF)))

(def (%make-valid-graft (key : :u8vector) (dom : :fixnum) (ep : :fixnum)
                        (seed : :fixnum)) => :u8vector
  (let* ((toks (u32vector (fx+ 100 seed) (fx+ 200 seed) (fx+ 300 seed) (fx+ 400 seed)))
         (pars (u32vector 0 0 1 2))
         (sp   (%make-u8-filled 32 (fx+ 17 seed)))
         (dr   (%make-u8-filled 32 (fx+ 91 seed))))
    (efg-pack-graft-capsule key dom ep 50 +efg-graft-flag-aead+ sp (fx+ 10 seed) toks pars dr)))

(define-algorithm-spec EpistemicFabricGovernorSpec. [AlgorithmVerificationSpec.]
  (engine: EpistemicFabricGovernorEngine.)
  (feature: 'epistemic-fabric-governor)

  (properties
    (property "conserved-burn-lease-and-monotonic-revocation" (spec)
      (trials: 180)
      (seed: 9401)
      ((dom   (gen-fixnum-range 1 50))
       (limit (gen-fixnum-range 10 80))
       (c1    (gen-fixnum-range 1 30))
       (c2    (gen-fixnum-range 1 30))
       (c3    (gen-fixnum-range 1 30)))
      (let ((st (efg-store-create 64)))
        (and (efg-register-tenant-lease! st dom 1 12 limit)
             (let* ((r1 (efg-debit-lease-atomic! st dom 1 1 c1))
                    (r2 (efg-debit-lease-atomic! st dom 1 1 c2))
                    (r3 (efg-debit-lease-atomic! st dom 1 1 c3))
                    (snap (efg-lease-snapshot-fast st dom))
                    (rev? (efg-revoke-tenant-lease! st dom))
                    (r4 (efg-debit-lease-atomic! st dom 1 1 1))
                    (snap2 (efg-lease-snapshot-fast st dom)))
               (and rev?
                    (efg-lease-snapshot-found? snap)
                    (fx>= (efg-lease-snapshot-burn-spent snap) 0)
                    (fx<= (efg-lease-snapshot-burn-spent snap) limit)
                    (eq? r4 'lease-revoked)
                    (fx= (efg-lease-snapshot-burn-spent snap2)
                         (efg-lease-snapshot-burn-spent snap))
                    (or (eq? r1 'ok) (eq? r1 'burn-exhausted))
                    (or (eq? r2 'ok) (eq? r2 'burn-exhausted))
                    (or (eq? r3 'ok) (eq? r3 'burn-exhausted))
                    (efg-all-safe? st))))))

    (property "graft-replay-rewind-epoch-and-tenant-isolation" (spec)
      (trials: 180)
      (seed: 9402)
      ((dom-a (gen-fixnum-range 1 25))
       (seed  (gen-fixnum-range 1 200))
       (raw-k (gen-fixnum-range 4 64)))
      (let* ((dom-b (fx+ dom-a 30))
             (raw-b (fx* raw-k 1024))
             (st    (efg-store-create 64))
             (key-a (efg-derive-tenant-key +efg-test-master-secret+ dom-a 1 4242))
             (key-b (efg-derive-tenant-key +efg-test-master-secret+ dom-b 1 4242))
             (cap-a (%make-valid-graft key-a dom-a 1 seed))
             (cap-stale (%make-valid-graft key-a dom-a 1 (fx+ seed 1))))
        (and (efg-register-tenant-lease! st dom-a 1 12 40)
             (efg-register-tenant-lease! st dom-b 1 12 40)
             (let* ((ok1    (efg-admit-graft-capsule! st cap-a key-a dom-a 1 3 raw-b))
                    (dup1   (efg-admit-graft-capsule! st cap-a key-a dom-a 1 3 raw-b))
                    (xdom   (efg-admit-graft-capsule! st cap-a key-b dom-b 1 3 raw-b))
                    (new-fl (efg-advance-rewind-epoch! st 1))
                    (stale1 (efg-admit-graft-capsule! st cap-stale key-a dom-a new-fl 3 raw-b))
                    (snap-a (efg-lease-snapshot-fast st dom-a)))
               (and (efg-graft-receipt-admitted? ok1)
                    (fx= (efg-graft-receipt-avoided-wire-bytes ok1)
                         (fx- raw-b +efg-compact-graft-bytes+))
                    (not (efg-graft-receipt-admitted? dup1))
                    (eq? (efg-graft-receipt-reason dup1) 'replay-detected)
                    (not (efg-graft-receipt-admitted? xdom))
                    (eq? (efg-graft-receipt-reason xdom) 'mac-mismatch)
                    (not (efg-graft-receipt-admitted? stale1))
                    (eq? (efg-graft-receipt-reason stale1) 'stale-or-rewound-epoch)
                    ;; Only the single valid graft charged burn quota!
                    (fx= (efg-lease-snapshot-burn-spent snap-a) 3)
                    (efg-all-safe? st))))))

    (property "sink-tail-exact-integer-ratio-and-anchor-conservation" (spec)
      (trials: 180)
      (seed: 9403)
      ((tot   (gen-fixnum-range 128 1024))
       (sk    (gen-fixnum-range 1 6))
       (tl    (gen-fixnum-range 4 24))
       (br    (gen-fixnum-range 0 4))
       (p-kib (gen-fixnum-range 1 8)))
      (let* ((st   (efg-store-create 16))
             (pbyt (fx* p-kib 1024))
             (rcpt (efg-certify-sink-tail-paging! st tot sk tl br pbyt)))
        (and (fx>= (efg-sink-tail-receipt-sink-pages rcpt) 1)
             (fx= (fx+ (efg-sink-tail-receipt-retained-pages rcpt)
                       (efg-sink-tail-receipt-evicted-pages rcpt))
                  tot)
             (if (efg-sink-tail-receipt-ratio-certified? rcpt)
               (and (>= (* tot +efg-sink-tail-scale+)
                        (* (efg-sink-tail-receipt-retained-pages rcpt)
                           +efg-sink-tail-ratio-floor+))
                    (fx> (efg-sink-tail-receipt-avoided-wire-bytes rcpt) 0))
               (fx= (efg-sink-tail-receipt-avoided-wire-bytes rcpt) 0))
             (efg-all-safe? st)))))

  (complexity
    (complexity-law "wait-free-seqlock-lease-snapshot-O1" (spec)
      (class: 'O-const)
      (sizes: (32 64 128 256))
      (setup: (n)
        (let ((st (efg-store-create (fxmax 64 n))))
          (let lp ((i 1))
            (when (fx<= i (fxmin 48 n))
              (efg-register-tenant-lease! st i 1 20 1000)
              (lp (fx+ i 1))))
          st))
      (op: (st n)
        (let ((dom (fx+ 1 (fxmodulo n 48))))
          (let lp ((k 0) (acc 0))
            (if (fx>= k 128)
              acc
              (let ((s (efg-lease-snapshot-fast st dom)))
                (lp (fx+ k 1)
                    (fx+ acc (efg-rewind-epoch st) (efg-lease-snapshot-burn-limit s))))))))
      (samples: 5)
      (max-slope: 0.40)))

  (benchmarks
    (benchmark "efg-seqlock-snapshot-and-sink-tail-hot-path" (spec)
      (iters: 4000)
      (warmup: 300)
      (samples: 3)
      (max-us-per-op: 25.0)
      (setup: ()
        (let ((st (efg-store-create 64)))
          (efg-register-tenant-lease! st 7 1 20 100000)
          st))
      (op: (st)
        (efg-lease-snapshot-fast st 7)
        (efg-certify-sink-tail-paging! st 256 4 24 4 4096)))))

(define-algorithm-test-suite epistemic-fabric-governor-core-spec-test
  "EpistemicFabricGovernor Declarative PBT, Complexity & Microbenchmark Spec"
  EpistemicFabricGovernorSpec.)

(defstruct test-dummy-stream () final: #t)
(defmethod {close test-dummy-stream} (lambda (_s) (void)))
(defmethod {address test-dummy-stream} (lambda (_s) #f))
(defmethod {network test-dummy-stream} (lambda (_s) #f))
(defmethod {open-stream! test-dummy-stream} (lambda (s _p) (cast Stream s)))
(defmethod {peer test-dummy-stream} (lambda (_s) "did:test:peer"))
(defmethod {peer-address test-dummy-stream} (lambda (_s) #f))
(defmethod {connection test-dummy-stream} (lambda (s) (cast Connection s)))
(defmethod {direction test-dummy-stream} (lambda (_s) 'outbound))
(defmethod {expire test-dummy-stream} (lambda (_s) #f))
(defmethod {id test-dummy-stream} (lambda (_s) 1))
(defmethod {protocol test-dummy-stream} (lambda (_s) "test"))
(defmethod {reader test-dummy-stream} (lambda (s) s))
(defmethod {writer test-dummy-stream} (lambda (s) s))
(defmethod {set-input-timeout! test-dummy-stream} (lambda (_s _t) (void)))
(defmethod {set-output-timeout! test-dummy-stream} (lambda (_s _t) (void)))
(defmethod {read test-dummy-stream} (lambda (_s _out _st _en _min) 0))
(defmethod {write test-dummy-stream} (lambda (_s _in _st _en) (fx- _en _st)))

(def (%make-test-peer-channel)
  (let ((ds (make-test-dummy-stream)))
    (make-peer-channel "did:test:peer" ds ds ds
                       (make-lf-queue) (make-atomic-fxbox 0)
                       (make-mutex 'test-tx-mu)
                       (make-condition-variable 'test-tx-cv)
                       (let ((comp (make-completion 'test-tx-done)))
                         (completion-try-post! comp #t)
                         comp)
                       (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                       (make-atomic-fxbox 0)
                       (make-lf-queue) (make-atomic-fxbox 0)
                       (make-atomic-fxbox 0) (make-atomic-fxbox 0))))

(def (%make-test-counters)
  (vector (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
          (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
          (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)))

(def epistemic-fabric-governor-pbt-test
  (test-suite "Epistemic Fabric Governor, True-SMP Concurrency & Twelve-Engine Closure"

    (test-case "True-SMP 4-thread burn-lease conservation and duplicate replay exclusion"
      (let* ((st    (efg-store-create 64))
             (key   (efg-derive-tenant-key +efg-test-master-secret+ 7 1 9001))
             (cap0  (%make-valid-graft key 7 1 11))
             (adm-c (make-atomic-fxbox 0))
             (rep-c (make-atomic-fxbox 0))
             (deb-c (make-atomic-fxbox 0)))
        (check (efg-register-tenant-lease! st 7 1 10 30) => #t)
        ;; 4 threads race to admit the exact same 284B capsule -> EXACTLY 1 admitted!
        (let ((ts (let lp ((i 0) (acc '()))
                    (if (fx>= i 4) acc
                      (lp (fx+ i 1)
                          (cons (spawn
                                  (lambda ()
                                    (let lp2 ((k 0))
                                      (when (fx< k 15)
                                        (let ((r (efg-admit-graft-capsule! st cap0 key 7 1 5 65536)))
                                          (cond
                                            ((efg-graft-receipt-admitted? r)
                                             (atomic-fxbox-fetch-add! adm-c 1 (memory-order relaxed)))
                                            ((eq? (efg-graft-receipt-reason r) 'replay-detected)
                                             (atomic-fxbox-fetch-add! rep-c 1 (memory-order relaxed)))))
                                        (lp2 (fx+ k 1))))))
                                acc))))))
          (for-each thread-join! ts)
          (check (atomic-fxbox-ref adm-c (memory-order acquire)) => 1)
          (check (atomic-fxbox-ref rep-c (memory-order acquire)) => 59))
        ;; 4 threads hammer remaining burn quota (25 remaining, 200 requests of cost 1) -> exact 25!
        (let ((ts (let lp ((i 0) (acc '()))
                    (if (fx>= i 4) acc
                      (lp (fx+ i 1)
                          (cons (spawn
                                  (lambda ()
                                    (let lp2 ((k 0))
                                      (when (fx< k 50)
                                        (when (eq? (efg-debit-lease-atomic! st 7 1 1 1) 'ok)
                                          (atomic-fxbox-fetch-add! deb-c 1 (memory-order relaxed)))
                                        (lp2 (fx+ k 1))))))
                                acc))))))
          (for-each thread-join! ts)
          (let ((snap (efg-lease-snapshot-fast st 7)))
            (check (atomic-fxbox-ref deb-c (memory-order acquire)) => 25)
            (check (efg-lease-snapshot-burn-spent snap) => 30)
            (check (efg-lease-snapshot-burn-limit snap) => 30)
            (check (efg-all-safe? st) => #t)))))

    (test-case "Hardened ensemble-peer-tx zero-orphan racing close & compact graft enqueue"
      (let* ((st   (efg-store-create 16))
             (key  (efg-derive-tenant-key +efg-test-master-secret+ 3 1 555))
             (cap  (%make-valid-graft key 3 1 5))
             (ch   (%make-test-peer-channel))
             (ctrs (%make-test-counters)))
        ;; Authenticated compact graft enqueues cleanly and records avoided wire bytes
        (check (enqueue-epistemic-graft-capsule! ctrs ch cap st 65536) => #t)
        (check (cdr (assq 'channel-tx-enqueued (efg-telemetry st))) => 1)
        (check (cdr (assq 'avoided-wire-bytes (efg-telemetry st)))
               => (fx- 65536 +efg-compact-graft-bytes+))
        ;; Reject malformed capsule length fail-closed
        (check (enqueue-epistemic-graft-capsule! ctrs ch (make-u8vector 64 0) st 65536) => #f)
        ;; Race 3 enqueue threads against close-data-channel! -> zero orphaned items remain!
        (let ((t-close (spawn (lambda ()
                                (thread-yield!)
                                (close-data-channel! ch #t st))))
              (t-enqs  (let lp ((i 0) (acc '()))
                         (if (fx>= i 3) acc
                           (lp (fx+ i 1)
                               (cons (spawn
                                       (lambda ()
                                         (let lp2 ((k 0))
                                           (when (fx< k 100)
                                             (enqueue-epistemic-graft-capsule! ctrs ch cap st 4096)
                                             (lp2 (fx+ k 1))))))
                                     acc))))))
          (thread-join! t-close)
          (for-each thread-join! t-enqs)
          (check (peer-channel-closed? ch) => #t)
          (check (lf-queue-empty? (peer-channel-tx-q ch)) => #t)
          (check (enqueue-epistemic-graft-capsule! ctrs ch cap st 4096) => #f)
          ;; Second close is idempotent
          (close-data-channel! ch #t st)
          (check (efg-all-safe? st) => #t))))

    (test-case "Sealed contract, SRFI-226 stage, telemetry collector, coordinator fence & 12-engine backbone"
      (let* ((st   (efg-store-create 32))
             (stg  (efg-fabric-stage st))
             (out  {stage-run stg '((total-pages . 256) (page-bytes . 4096))})
             (col  (.o (:: @ EfgTelemetryCollector.) store: st))
             (ents (telemetry-collect col))
             (bb   (epistemic-backbone-create))
             (key  (efg-derive-tenant-key +efg-test-master-secret+ 11 1 7777))
             (cap1 (%make-valid-graft key 11 1 1))
             (cap2 (%make-valid-graft key 11 1 2)))
        (check (element? EpistemicFabricGovernorContract EpistemicFabricGovernorEngine.) => #t)
        (check (engine-contract-admissible? EpistemicFabricGovernorEngine. '((domain-tag . 11))) => #t)
        (check (cdr (assq 'efg-all-safe? out)) => #t)
        (check (efg-sink-tail-receipt-ratio-certified? (cdr (assq 'efg-sink-tail-receipt out))) => #t)
        (check (fx>= (length ents) 5) => #t)
        ;; Twelve-engine backbone supersession immediately invalidates pre-rewind peer grafts!
        (check (fx= +EEB-BACKED-ENGINES+ 12) => #t)
        (check (epistemic-backbone-register-fabric-lease! bb 11 1 20 50) => #t)
        (let ((r1 (epistemic-backbone-admit-peer-graft! bb cap1 key 11 1 2 65536)))
          (check (efg-graft-receipt-admitted? r1) => #t))
        ;; Supersession advances fabric rewind floor -> cap2 (epoch 1) is rejected!
        (epistemic-backbone-on-supersession! bb)
        (check (fx= (epistemic-backbone-fabric-rewind-epoch bb) 2) => #t)
        (let ((r2 (epistemic-backbone-admit-peer-graft! bb cap2 key 11 2 2 65536)))
          (check (efg-graft-receipt-admitted? r2) => #f)
          (check (eq? (efg-graft-receipt-reason r2) 'stale-or-rewound-epoch) => #t))
        ;; Sink-Tail certification updates backbone avoided bytes
        (let ((sr (epistemic-backbone-certify-sink-tail! bb 256 4 24 4 4096)))
          (check (efg-sink-tail-receipt-admitted? sr) => #t)
          (check (fx> (efg-sink-tail-receipt-avoided-wire-bytes sr) 0) => #t))
        ;; Coordinator atomic close fence blocks post-close admit without UAF
        (let* ((tmp-pack (string-append "/tmp/efg-coord-test-" (number->string (random-integer 1000000)) ".kpack"))
               (coord    (emmu-coordinator-create-for-profile Qwen4MoeModelProfile. 8 tmp-pack 16 16 65536 4))
               (frame    (make-emmu-interop-frame (%make-u8-filled 32 1) (%make-u8-filled 32 2)
                                                  0 '() 10 1)))
          (check (emmu-coordinator-closed? coord) => #f)
          (check (emmu-coordinator-close! coord) => #t)
          (check (emmu-coordinator-close! coord) => #f)
          (check (emmu-coordinator-closed? coord) => #t)
          (let ((rcpt (emmu-coordinator-admit-and-checkpoint!
                        coord frame 0 (%make-u8-filled 16 3) #f
                        (make-u8vector 2 0) (make-f32vector 8 0.0) 2 4 (make-f32vector 4 0.0) 8 100)))
            (check (emmu-coord-receipt-admitted? rcpt) => #f)
            (check (emmu-coord-receipt-reason rcpt) => 'coordinator-closed))
          (when (file-exists? tmp-pack) (delete-file tmp-pack)))
        ;; Exact-once atomic shutdown freezes both standalone store and 12-engine backbone
        (check (efg-close! st) => #t)
        (check (efg-close! st) => #f)
        (check (efg-closed? st) => #t)
        (check (epistemic-backbone-close! bb) => #t)
        (check (epistemic-backbone-close! bb) => #f)
        (check (epistemic-backbone-closed? bb) => #t)
        (check (epistemic-backbone-all-engines-safe? bb) => #f)))))
