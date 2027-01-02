;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority EMMU-KV Fabric Session, Zero-Raw-Mutex Storage/Transport
;;; & Atomic Epoch-Ledger Convergence Verification Suite
;;; (`t/yanxu/Runtime/emmu-kv/fabric-session-single-authority-convergence-pbt-test.ss`).

(import :std/test
        :std/sync/atomic
        :std/crypto/libcrypto
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type validate)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        (only-in :tao3k/kontinuum/std/ops/hash-ops +fnv64-offset+ +u32-mask+ fnv64-mix-u32)
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/interface
        :tao3k/kontinuum/runtime/emmu-kv/delc-graph-session
        :tao3k/kontinuum/runtime/emmu-kv/still-arena-ops
        :tao3k/kontinuum/std/lease/profile-bundle
        :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        :tao3k/kontinuum/runtime/emmu-kv/spec-memo-index
        :tao3k/kontinuum/runtime/emmu-kv/epoch-continuation-ring
        :tao3k/kontinuum/std/lease/shm-slab-engine
        :tao3k/kontinuum/runtime/emmu-kv/offheap-tcp-lane
        :tao3k/kontinuum/runtime/emmu-kv/fabric-session
        :tao3k/kontinuum/runtime/emmu-kv/features/fabric-session/types
        :tao3k/kontinuum/runtime/emmu-kv/features/fabric-session/objects
        :tao3k/kontinuum/runtime/emmu-kv/features/fabric-session/interface
        (except-in :tao3k/kontinuum/runtime/emmu-kv/features/fabric-session/interface Feature))

(export fabric-session-single-authority-convergence-pbt-test)

(def (%rm-quiet! p)
  (when (and (string? p) (with-catch (lambda (_) #f) (lambda () (file-info p #f))))
    (with-catch void (lambda () (delete-file p)))))

(def (%mix-u64 h v)
  (let* ((lo (bitwise-and v +u32-mask+))
         (hi (bitwise-and (arithmetic-shift v -32) +u32-mask+)))
    (fnv64-mix-u32 (fnv64-mix-u32 h lo) hi)))

(def (%make-valid-kdt-and-digest max-sram)
  (let ((kdt (make-u32vector 8 0)))
    (u32vector-set! kdt 0 (bitwise-ior 1 (arithmetic-shift 1 16))) ;; op-kind=1, weight-dtype=1
    (u32vector-set! kdt 1 (bitwise-ior 0 (arithmetic-shift 1 8)))  ;; regime=0, audit-0ulp-ok=1
    (u32vector-set! kdt 2 1)      ;; min-b
    (u32vector-set! kdt 3 64)     ;; max-b
    (u32vector-set! kdt 4 1)      ;; min-n
    (u32vector-set! kdt 5 4096)   ;; max-n
    (u32vector-set! kdt 6 max-sram) ;; sram-bytes
    (u32vector-set! kdt 7 1)      ;; kernel-slot-id
    (let* ((h (fnv64-mix-u32 +fnv64-offset+ #x4B4B4454))
           (h (fnv64-mix-u32 h 1))
           (h (fnv64-mix-u32 h 1))
           (h (fnv64-mix-u32 h max-sram))
           (h (fnv64-mix-u32 h 1))
           (h (let lp ((i 0) (acc h))
                (if (fx>= i 8)
                  (if (= acc 0) 1 acc)
                  (lp (fx+ i 1) (fnv64-mix-u32 acc (u32vector-ref kdt i)))))))
      (values kdt h))))

(def (%make-valid-policy-and-digests spec-win workers kdt-d)
  (let ((pol (make-u32vector 14 0)))
    (u32vector-set! pol 4 spec-win)
    (u32vector-set! pol 5 256)
    (u32vector-set! pol 7 80)
    (u32vector-set! pol 8 92)
    (u32vector-set! pol 9 98)
    (u32vector-set! pol 11 12) ;; require-poo | require-0ulp
    (u32vector-set! pol 12 workers)
    (let* ((h0 (fnv64-mix-u32 (fnv64-mix-u32 +fnv64-offset+ #x4B52504C) 1))
           (pdig (let lp ((i 0) (acc h0))
                   (if (fx>= i 14)
                     (if (= acc 0) 1 acc)
                     (lp (fx+ i 1) (fnv64-mix-u32 acc (u32vector-ref pol i))))))
           (wbt-d 1111)
           (plan-d 2222)
           (bh0 (fnv64-mix-u32 (fnv64-mix-u32 +fnv64-offset+ #x4B50424E) 1))
           (bh1 (%mix-u64 (%mix-u64 (%mix-u64 (%mix-u64 bh0 wbt-d) plan-d) kdt-d) pdig))
           (bh2 (fnv64-mix-u32 bh1 1))
           (bdig (if (= bh2 0) 1 bh2)))
      (values pol wbt-d plan-d kdt-d pdig bdig))))

(def (%install-bundle-gen! gen (spec-win 4) (workers 4))
  (let-values (((kdt kdt-d) (%make-valid-kdt-and-digest 4096)))
    (let-values (((pol wbt-d plan-d _kd pdig bdig)
                  (%make-valid-policy-and-digests spec-win workers kdt-d)))
      (profile-bundle-install-atomic-u32!
        kdt 1 4096 pol 14 1 gen wbt-d plan-d kdt-d pdig bdig))))

(define-algorithm-spec EmmuKvFabricSessionConvergenceSpec. [AlgorithmVerificationSpec.]
  (engine: EmmuKvFabricSessionCoordinator.)
  (feature: 'emmu-kv-single-authority-fabric-session)
  (properties
    (property "still-arena-close-enforces-owned-unlink-and-zero-leak-release" (spec)
      (trials: 24)
      (seed: 20261221)
      ((idx (gen-fixnum-range 1 9999)))
      (let* ((victim (string-append "/tmp/kontinuum-fabric-victim-" (number->string idx) ".dat"))
             (owned  (string-append "/tmp/kontinuum-fabric-owned-" (number->string idx) ".dat"))
             (out-m  (make-u64vector 2 0))
             (out-f  (make-u64vector 2 0)))
        (unwind-protect
          (begin
            (call-with-output-file [path: victim create: 'maybe truncate: #t]
              (lambda (p) (display "keep" p)))
            ;; Unowned invalid address MUST NOT unlink victim
            (still-arena-close 0 0 victim 1)
            (let* ((v1 (file-exists? victim))
                   ;; Memory arena close MUST NOT unlink victim
                   (rc-m (still-arena-open "" 16384 2 out-m))
                   (am   (u64vector-ref out-m 0)))
              (still-arena-close am 16384 victim 1)
              (let* ((v2 (file-exists? victim))
                     (m-closed (not (still-arena-slot-open? am)))
                     ;; File arena close with mismatched path MUST NOT unlink victim or owned
                     (rc-f (still-arena-open owned 16384 1 out-f))
                     (af   (u64vector-ref out-f 0)))
                (still-arena-close af 16384 victim 1)
                (let* ((v3 (file-exists? victim))
                       (o-still (file-exists? owned))
                       (f-closed (not (still-arena-slot-open? af)))
                       ;; Second close on same closed slot MUST NOT unlink
                       (_ (still-arena-close af 16384 owned 1))
                       (o-still-2 (file-exists? owned)))
                  ;; Genuine owned file close unlinks exactly once
                  (let* ((owned2 (string-append "/tmp/kontinuum-fabric-owned2-" (number->string idx) ".dat"))
                         (out-f2 (make-u64vector 2 0))
                         (rc-f2  (still-arena-open owned2 16384 1 out-f2))
                         (af2    (u64vector-ref out-f2 0)))
                    (still-arena-close af2 16384 owned2 1)
                    (let ((o2-gone (not (file-exists? owned2))))
                      (%rm-quiet! owned2)
                      (and (fx= rc-m 1) (fx= rc-f 1) (fx= rc-f2 1)
                           v1 v2 v3 m-closed f-closed o-still o-still-2 o2-gone)))))))
          (begin
            (%rm-quiet! victim)
            (%rm-quiet! owned)))))

    (property "profile-bundle-monotonic-high-water-and-non-resurrecting-rollback" (spec)
      (trials: 30)
      (seed: 20261222)
      ((g1 (gen-fixnum-range 1 50))
       (d2 (gen-fixnum-range 1 20))
       (d3 (gen-fixnum-range 1 20)))
      (let* ((g2 (fx+ g1 d2))
             (g3 (fx+ g2 d3)))
        (profile-bundle-reset!)
        (let* ((i1 (%install-bundle-gen! g1 4 4))
               (dup (%install-bundle-gen! g1 4 4))
               (rb0 (profile-bundle-rollback!))
               (i2 (%install-bundle-gen! g2 6 4))
               (rb1 (profile-bundle-rollback!))
               (gen-after-rb1 (profile-bundle-active-generation))
               ;; Second rollback MUST NOT resurrect discarded g2!
               (rb2 (profile-bundle-rollback!))
               ;; Replay of discarded g2 MUST fail closed because max-gen == g2!
               (replay-g2 (%install-bundle-gen! g2 6 4))
               ;; Fresh strictly higher g3 MUST succeed
               (i3 (%install-bundle-gen! g3 8 4))
               (gen-final (profile-bundle-active-generation)))
          (profile-bundle-reset!)
          (and (fx= i1 1) (fx= dup 0) (fx= rb0 0) (fx= i2 1)
               (fx= rb1 1) (fx= gen-after-rb1 g1)
               (fx= rb2 0) (fx= replay-g2 0)
               (fx= i3 1) (fx= gen-final g3)))))

    (property "epoch-ledger-monotonic-and-rejects-symlinks" (spec)
      (trials: 20)
      (seed: 20261223)
      ((e1 (gen-fixnum-range 1 100))
       (d2 (gen-fixnum-range 1 100)))
      (let* ((e2 (fx+ e1 d2))
             (p  (string-append "/tmp/kontinuum-fabric-epoch-" (number->string e1) "-" (number->string e2) ".bin"))
             (sl (string-append p ".symlink")))
        (unwind-protect
          (begin
            (%rm-quiet! p)
            (%rm-quiet! sl)
            (let* ((r0  (epoch-ledger-read p))
                   (w1  (epoch-ledger-persist! p e1))
                   (r1  (epoch-ledger-read p))
                   (reg (epoch-ledger-persist! p e1))
                   (w2  (epoch-ledger-persist! p e2))
                   (r2  (epoch-ledger-read p))
                   (reg2 (epoch-ledger-persist! p e1)))
              (create-symbolic-link p sl)
              (let ((sym-r (epoch-ledger-read sl))
                    (sym-w (epoch-ledger-persist! sl (fx+ e2 1))))
                (and (= r0 0) (= w1 e1) (= r1 e1) (= reg -2)
                     (= w2 e2) (= r2 e2) (= reg2 -2)
                     (= sym-r -1) (= sym-w -1)))))
          (begin
            (%rm-quiet! sl)
            (%rm-quiet! p)))))

    (property "memo-destroy-clears-slots-and-forced-compact-clamps-short-vectors" (spec)
      (trials: 30)
      (seed: 20261224)
      ((ft-len (gen-fixnum-range 0 6))
       (req-f  (gen-fixnum-range 1 12)))
      (let ((idx  (smt-index-create 16 16))
            (ring (epoch-ring-create 16)))
        (let* ((toks (u32vector 10 20 30 40 50 60 70 80))
               (rec  (smt-index-record! idx 999 1 0 1 toks 8))
               (tails (u32vector 10 20 30 40  10 20 30 40))
               (ftoks (make-u32vector ft-len 77))
               (flens (u32vector req-f req-f))
               (otoks (make-u32vector 16 0))
               (olens (make-u32vector 2 0))
               (omsks (make-u64vector 2 0))
               ;; Deliberately pass stride=8 larger than ft-len to verify zero OOB crash!
               (comp  (smt-index-h21-compact-batch!
                        idx 999 1 tails ftoks flens 8 2 8 otoks olens omsks)))
          (smt-index-destroy! idx)
          (smt-index-destroy! idx)
          (epoch-ring-destroy! ring)
          (epoch-ring-destroy! ring)
          (let* ((slots (smt-direct-index-slots idx))
                 (all-cleared?
                   (let lp ((i 0))
                     (cond ((fx>= i (vector-length slots)) #t)
                           ((vector-ref slots i) #f)
                           (else (lp (fx+ i 1)))))))
            (and (fx= rec 1)
                 (fx>= comp 0)
                 (smt-index-closed-check? idx)
                 (fx= (smt-direct-index-live-traces idx) 0)
                 all-cleared?
                 (epoch-ring-destroyed? ring)))))))

  (complexity
    (law "wait-free-memo-and-ring-closed-checks-are-o-const" (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n)
        (let ((idx  (smt-index-create (fxmin n 1024) 16))
              (ring (epoch-ring-create n)))
          (cons idx ring)))
      (op: (state _n)
        (let ((idx  (car state))
              (ring (cdr state)))
          (and (not (smt-index-closed-check? idx))
               (not (epoch-ring-destroyed? ring)))))))

  (benchmarks
    (benchmark "wait-free-memo-and-ring-closed-hotpath" (spec)
      (iters: 5000)
      (warmup: 200)
      (samples: 3)
      (max-us-per-op: 20.0)
      (setup: ()
        (cons (smt-index-create 64 16) (epoch-ring-create 64)))
      (op: (state)
        (and (not (smt-index-closed-check? (car state)))
             (not (epoch-ring-destroyed? (cdr state))))))))

(def fabric-session-single-authority-convergence-pbt-test
  (test-suite "Single-Authority EMMU-KV Fabric Session & Zero-Raw-Mutex Convergence"
    (verify-spec-in-test-suite! EmmuKvFabricSessionConvergenceSpec.)

    (test-case "Yuanxu Feature contract, sealed EmmuKvScopeType, and tracked CLOS-MOP regimes"
      (let* ((core-exports (.@ EmmuKv core exports))
             (refined      (EnableEmmuKvFabricSession core-exports)))
        (validate EmmuKvScopeType core-exports)
        (validate EmmuKvScopeType refined)
        (validate EmmuKvFabricSessionFeatureContract refined)
        (check (eq? (.@ Feature contract) EmmuKvFabricSessionFeatureContract) => #t)
        (check (fabric-session-regime-owned-guards? 'cold-novelty) => #t)
        (check (fabric-session-regime-owned-guards? 'recurrent-barrier) => #t)
        (check (fabric-session-regime-owned-guards? 'unknown-regime) => #f)
        (let ((idx  (smt-index-create 16 16))
              (ring (epoch-ring-create 16)))
          (check (engine-contract-admissible?
                   EmmuKvFabricSessionCoordinator.
                   (list (cons 'memo-index idx) (cons 'epoch-ring ring)))
                 => #t)
          (smt-index-destroy! idx)
          (check (engine-contract-admissible?
                   EmmuKvFabricSessionCoordinator.
                   (list (cons 'memo-index idx) (cons 'epoch-ring ring)))
                 => #f)
          (epoch-ring-destroy! ring))
        (let ((caps (engine-capabilities EmmuKvFabricSessionCoordinator.))
              (sp-c (engine-specialize EmmuKvFabricSessionCoordinator. ColdNoveltyServingRegime.))
              (sp-r (engine-specialize EmmuKvFabricSessionCoordinator. RecurrentBarrierServingRegime.)))
          (check (and (memq 'zero-raw-mutex-emmu-kv-plane caps)
                      (memq 'locked-tear-free-session-telemetry caps)
                      (memq 'ownership-verified-exact-once-arena-unlink caps)
                      (memq 'monotonic-high-water-non-resurrecting-profile-bundle caps)
                      (memq 'serialized-no-follow-monotonic-epoch-ledger caps)
                      (memq 'owned-mutex-condvar-striped-aead-transport caps)
                      #t)
                 => #t)
          (check (cdr (assq 'regime-key sp-c)) => 'cold-novelty)
          (check (cdr (assq 'regime-key sp-r)) => 'recurrent-barrier))))

    (test-case "Multi-actor concurrent DELC telemetry, monotonic epoch-ledger, profile-bundle & striped TCP lane"
      ;; 1. 6-actor concurrent DELC session turns + locked telemetry reads (zero torn crashes!)
      (let* ((rt-key 'fabric-session-concurrent-rt)
             (err-b  (make-atomic-fxbox 0))
             (done-b (make-atomic-fxbox 0)))
        (delc-session-reset! rt-key)
        (let ((actors
               (map (lambda (aid)
                      (spawn/name 'fabric-delc-actor
                        (lambda ()
                          (with-catch
                            (lambda (_e) (atomic-fxbox-fetch-add! err-b 1 (memory-order acquire-release)))
                            (lambda ()
                              (let lp ((k 0))
                                (when (fx< k 6)
                                  (let* ((msgs (list (hash ("role" "user")
                                                           ("content" (string-append "fact alpha=" (number->string aid)
                                                                                     "-" (number->string k))))))
                                         (proj (delc-session-execute-turn! rt-key msgs))
                                         (tel  (delc-projection-telemetry-hash proj)))
                                    (unless (and (hash-table? tel)
                                                 (fx>= (hash-ref tel "total_steps") 1)
                                                 (fx>= (hash-ref tel "graph_nodes_total") 0))
                                      (atomic-fxbox-fetch-add! err-b 1 (memory-order acquire-release))))
                                  (lp (fx+ k 1))))))
                          (atomic-fxbox-fetch-add! done-b 1 (memory-order acquire-release)))))
                    '(1 2 3 4 5 6))))
          (for-each thread-join! actors)
          (delc-session-reset! rt-key)
          (check (atomic-fxbox-ref done-b (memory-order acquire)) => 6)
          (check (atomic-fxbox-ref err-b (memory-order acquire)) => 0)))

      ;; 2. 6-actor concurrent racing epoch-ledger persistence (strict monotonicity, zero regression!)
      (let* ((ep-path "/tmp/kontinuum-fabric-concurrent-epoch.bin")
             (err-b   (make-atomic-fxbox 0)))
        (unwind-protect
          (begin
            (%rm-quiet! ep-path)
            (let ((actors
                   (map (lambda (aid)
                          (spawn/name 'fabric-epoch-actor
                            (lambda ()
                              (let lp ((k 1))
                                (when (fx<= k 15)
                                  (let* ((cand (fx+ (fx* k 10) aid))
                                         (rc   (epoch-ledger-persist! ep-path cand)))
                                    (unless (or (= rc cand) (= rc -2))
                                      (atomic-fxbox-fetch-add! err-b 1 (memory-order acquire-release))))
                                  (lp (fx+ k 1)))))))
                        '(1 2 3 4 5 6))))
              (for-each thread-join! actors)
              (check (atomic-fxbox-ref err-b (memory-order acquire)) => 0)
              (check (epoch-ledger-read ep-path) => 156)))
          (%rm-quiet! ep-path)))

      ;; 3. Striped AEAD TCP lane roundtrip exercising owned-mutex condvar waits (`%cv-wait-relock!`)
      (when (tcp-aead-available?)
        (let* ((key32 (random-bytes 32))
               (p-src "/tmp/kontinuum-fabric-tcp-src.ring")
               (p-dst "/tmp/kontinuum-fabric-tcp-dst.ring")
               (src-r (begin (%rm-quiet! p-src) (shm-engine-open! %still-shm-mmap-ops p-src 1 4 4096 #t)))
               (dst-r (begin (%rm-quiet! p-dst) (shm-engine-open! %still-shm-mmap-ops p-dst 2 4 4096 #t)))
               (srv   (open-tcp-data-server! dst-r "127.0.0.1" 2 key32 #t #t #t))
               (cli   (connect-tcp-data-client! src-r (tcp-server-ports srv) "127.0.0.1" key32 #t #t)))
          (unwind-protect
            (let-values (((sl ep) (shm-engine-acquire-write! src-r)))
              (let* ((payload (string->bytes "fabric-session-owned-condvar-aead-slab"))
                     (plen    (u8vector-length payload))
                     (dig     (shm-engine-write-seal! src-r sl ep payload plen 7 0 #t))
                     (entries (make-u64vector 4 0)))
                (u64vector-set! entries 0 ep)
                (u64vector-set! entries 1 (bitwise-ior (arithmetic-shift sl 32) plen))
                (u64vector-set! entries 2 dig)
                (u64vector-set! entries 3 0)
                (check (tcp-client-send-batch! cli 1 entries 7 0) => 1)
                (check (tcp-client-flush! cli 2000) => #t)
                (check (tcp-server-wait-recv! srv 1 2000) => #t)
                (let ((st (tcp-server-stats srv)))
                  (check (cdr (assq 'recv-slabs st)) => 1)
                  (check (cdr (assq 'auth-failures st)) => 0))))
            (begin
              (close-tcp-data-client! cli)
              (close-tcp-data-server! srv)
              (shm-engine-close! src-r #t)
              (shm-engine-close! dst-r #t)
              (%rm-quiet! p-src)
              (%rm-quiet! p-dst))))))))
