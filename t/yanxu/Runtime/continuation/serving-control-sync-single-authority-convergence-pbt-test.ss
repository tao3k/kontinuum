;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Serving Control Sync Governor & Zero-Raw-Mutex Convergence
;;; Verification Suite (PBT, O-const complexity, microbenchmark & multi-actor
;;; adversarial stress across continuation, epistemic, delimited-control, and
;;; scheduler planes).

(import :std/error
        :std/interface
        :std/sync/atomic
        :std/sync/mutex-guard
        :std/sync/threads
        :std/test
        (only-in :clan/poo/object .@ .o)
        (only-in :clan/poo/type element?)
        (only-in :clan/poo/testing/property gen-fixnum-range)
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/runtime/continuation/interface
        :tao3k/kontinuum/runtime/continuation/control-sync-governor
        :tao3k/kontinuum/runtime/continuation/features/control-sync-governor/types
        :tao3k/kontinuum/runtime/continuation/features/control-sync-governor/objects
        :tao3k/kontinuum/runtime/continuation/features/control-sync-governor/interface
        :tao3k/kontinuum/runtime/concurrency/continuation-core
        :tao3k/kontinuum/runtime/concurrency/continuation-registry
        :tao3k/kontinuum/runtime/continuation/features/demand-ascent/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/mop
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/store
        :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/pipeline
        :tao3k/kontinuum/runtime/residency/features/ascent-policy-cone/workflow-planner
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/checkpoint
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/dag-auto-merge
        :tao3k/kontinuum/runtime/residency/features/pareto-kdt-governor/governor
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/mode-selector)

(export serving-control-sync-single-authority-pbt-test
        serving-control-sync-single-authority-convergence-pbt-test)

(def (%join-all ths)
  (for-each (lambda (th) (thread-join! th)) ths))

(def (%mk-tmp-path stem)
  (string-append "/tmp/kont_ctrl_sync_test_"
                 (number->string (##os-getpid)) "_" stem))

(def (%safe-rm path)
  (with-catch (lambda (_) (void))
    (lambda ()
      (when (with-catch (lambda (_) #f) (lambda () (and (file-info path #f) #t)))
        (delete-file path)))))

(define-algorithm-spec ServingControlSyncConvergenceSpec. [AlgorithmVerificationSpec.]
  (engine: ControlSyncGovernorCoordinator.)
  (feature: 'control-sync-governor)

  (properties
    (property "atomic-fxbox-max-never-regresses-below-prior-or-incoming"
      (spec)
      (trials: 64)
      (seed: 911)
      ((a (gen-fixnum-range 0 1000))
       (b (gen-fixnum-range 0 1000))
       (c (gen-fixnum-range 0 1000)))
      (let ((bx (make-atomic-fxbox a)))
        (let* ((r1 (atomic-fxbox-max! bx b))
               (r2 (atomic-fxbox-max! bx c)))
          (and (fx= r1 (fxmax a b))
               (fx= r2 (fxmax r1 c))
               (fx>= r2 a)
               (fx>= r2 b)
               (fx>= r2 c)))))

    (property "atomic-fxbox-ior-preserves-all-set-bits"
      (spec)
      (trials: 64)
      (seed: 912)
      ((m1 (gen-fixnum-range 0 65535))
       (m2 (gen-fixnum-range 0 65535)))
      (let ((bx (make-atomic-fxbox 0)))
        (atomic-fxbox-ior! bx m1)
        (let ((final (atomic-fxbox-ior! bx m2)))
          (and (fx= final (fxior m1 m2))
               (fx= (fxand final m1) m1)
               (fx= (fxand final m2) m2)))))

    (property "valid-exact-u32-rejects-all-negative-values"
      (spec)
      (trials: 64)
      (seed: 913)
      ((neg (gen-fixnum-range -10000 -1))
       (pos (gen-fixnum-range 0 100000)))
      (and (not (valid-exact-u32? neg))
           (valid-exact-u32? pos))))

  (complexity
    (law "wait-free-cow-cache-ref-o-const"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (sz)
        (let ((cache (create-cow-bounded-cache 'pbt-cow-o-const 2048)))
          (let seed ((i 0))
            (when (fx< i (fxmin 64 sz))
              (cow-cache-get-or-insert! cache (string-append "k-" (number->string i))
                                        (lambda () (fx+ i 100)) void)
              (seed (fx+ i 1))))
          cache))
      (op: (cache _sz)
        (cow-cache-ref cache "k-7"))))

  (benchmarks
    (benchmark "wait-free-cow-cache-ref-atomic-read"
      (spec)
      (iters: 20000)
      (warmup: 2000)
      (samples: 3)
      (setup: ()
        (let ((cache (create-cow-bounded-cache 'pbt-cow-bench 64)))
          (cow-cache-get-or-insert! cache "hot-schema" (lambda () 42) void)
          cache))
      (op: (cache)
        (cow-cache-ref cache "hot-schema")))))

(define-algorithm-test-suite serving-control-sync-single-authority-pbt-test
  "Runtime.Continuation Single-Authority Serving Control Sync PBT, O-const & Benchmark"
  ServingControlSyncConvergenceSpec.)

(def serving-control-sync-single-authority-convergence-pbt-test
  (test-suite "Single-Authority Serving Control Sync Governor & 4-Plane Convergence"

    (test-case "Yuanxu +control-sync-governor feature contract and zero-raw-mutex summary"
      (check (element? ContinuationControlSyncContract ControlSyncGovernorCoordinator.) => #t)
      (check (.@ Continuation identity) => 'continuation)
      (check (and (memq 'control-sync-governor (.@ Continuation features)) #t) => #t)
      (check (eq? (.@ Feature refine) EnableControlSyncGovernor) => #t)
      (check (eq? (.@ Feature contract) ControlSyncGovernorFeatureScopeType) => #t)
      (let* ((refined (EnableControlSyncGovernor (.o)))
             (feat (.@ refined control-sync-governor)))
        (check (element? ControlSyncGovernorFeatureScopeType refined) => #t)
        (check (element? ControlSyncGovernorFeatureRecord feat) => #t))
      (check (.@ Feature requires) => '())
      (check (.@ ControlSyncGovernorCoordinator. governed-plane-count) => 4)
      (check (.@ ControlSyncGovernorCoordinator. raw-control-plane-mutex-count) => 0)
      (check (.@ ControlSyncGovernorCoordinator. zero-server-imports-in-runtime?) => #t)
      (let ((sum (control-sync-governor-summary)))
        (check (cdr (assq 'raw-mutex-count sum)) => 0)
        (check (length (cdr (assq 'governed-planes sum))) => 4)))

    (test-case "Domain 1: 6-actor concurrent Ascent continuation-demand and workflow-planner storm"
      (let* ((reg (make-parked-continuation-registry))
             (mk-dem (lambda (keys opq?)
                       (make-frame-demand-descriptor
                         keys opq? 0 0 0 "ctrl-sync" 1 '()
                         (map (lambda (k) (cons k 4)) keys))))
             (sf (lambda () 0))
             (iv (lambda () #t))
             (af (lambda () #t))
             (e1 (registry-register! reg 'b1 1 (mk-dem '(f1 f2) #f) sf iv af))
             (e2 (registry-register! reg 'b2 1 (mk-dem '(f3) #f) sf iv af))
             (e3 (registry-register! reg 'b3 1 (mk-dem '() #t) sf iv af))
             (id1 (parked-cont-entry-id e1))
             (id2 (parked-cont-entry-id e2))
             (id3 (parked-cont-entry-id e3))
             (ok-cnt (make-atomic-fxbox 0))
             (errs (make-atomic-fxbox 0)))
        (let ((ths
               (let lp ((tid 0) (acc '()))
                 (if (fx>= tid 6)
                   acc
                   (lp (fx+ tid 1)
                       (cons
                         (spawn/name (string->symbol (string-append "oracle-actor-" (number->string tid)))
                           (lambda ()
                             (let iter ((k 0))
                               (when (fx< k 10)
                                 (with-catch
                                   (lambda (_e)
                                     (atomic-fxbox-fetch-add! errs 1 (memory-order relaxed)))
                                   (lambda ()
                                     (let ((rep (ascent-analyze-parked-continuations
                                                  reg '(f1) '(f3) '((f1 . f2)))))
                                       (let-values (((sok? _srep)
                                                     (ascent-verify-workflow-schedule
                                                       '("a" "b" "c")
                                                       '(("b" . "a") ("c" . "b"))
                                                       '(("b" . "a") ("c" . "b"))
                                                       '("a" "b" "c")))
                                                    ((fok? frep)
                                                     (ascent-workflow-ready-frontier
                                                       '("a" "b" "c" "d")
                                                       '(("b" . "a") ("c" . "b") ("d" . "c"))
                                                       '("a") '("c"))))
                                         (when (and (equal? (cont-ascent-demand-report-affected-cont-ids rep)
                                                            (list id1 id3))
                                                    (equal? (cont-ascent-demand-report-immune-cont-ids rep)
                                                            (list id2))
                                                    sok? fok?
                                                    (equal? (cdr (assq 'ready-tasks frep)) '("b"))
                                                    (equal? (cdr (assq 'blocked-tasks frep)) '("d")))
                                           (atomic-fxbox-fetch-add! ok-cnt 1 (memory-order relaxed)))))))
                                 (when (fx= (fxremainder k 3) 0) (thread-yield!))
                                 (iter (fx+ k 1))))))
                         acc))))))
          (%join-all ths)
          (registry-unregister! reg id1)
          (registry-unregister! reg id2)
          (registry-unregister! reg id3)
          (check (atomic-fxbox-ref errs (memory-order acquire)) => 0)
          (check (atomic-fxbox-ref ok-cnt (memory-order acquire)) => 60))))

    (test-case "Domain 2: Monotonic atomic-fxbox-max!, lossless atomic-fxbox-ior!, and 6-actor fastweight store storm"
      ;; 2A. Monotonic CAS max rejects lagging updates under 6 concurrent actors
      (let ((ep-box (make-atomic-fxbox 1))
            (cone-box (make-atomic-fxbox 0))
            (regress-cnt (make-atomic-fxbox 0)))
        (let ((ths
               (let lp ((tid 0) (acc '()))
                 (if (fx>= tid 6)
                   acc
                   (lp (fx+ tid 1)
                       (cons
                         (spawn/name 'fw-atomic-actor
                           (lambda ()
                             (let ((my-bit (fxarithmetic-shift-left 1 tid)))
                               (let iter ((k 0))
                                 (when (fx< k 150)
                                   (let* ((before (atomic-fxbox-ref ep-box (memory-order acquire)))
                                          (target (if (fx= (fxremainder k 2) 0) (fx+ k tid 10) 2))
                                          (after  (atomic-fxbox-max! ep-box target)))
                                     (when (fx< after before)
                                       (atomic-fxbox-fetch-add! regress-cnt 1 (memory-order relaxed))))
                                   (atomic-fxbox-ior! cone-box my-bit)
                                   (when (fx= (fxremainder k 25) 0) (thread-yield!))
                                   (iter (fx+ k 1)))))))
                         acc))))))
          (%join-all ths)
          (check (atomic-fxbox-ref regress-cnt (memory-order acquire)) => 0)
          (check (atomic-fxbox-ref ep-box (memory-order acquire)) => 163)
          (check (atomic-fxbox-ref cone-box (memory-order acquire)) => #b111111)))
      ;; 2B. Live SymbolicFastWeightStore under concurrent distill + match + lagging invalidate
      (let-values (((fw-if fw-raw) (make-symbolic-fastweight-store-iface)))
        (using (fw fw-if :- SymbolicFastWeightStoreIface)
          (let ((r0 (make-symbolic-fast-weight-rule
                      "fw-r0" 'coding-edit '("fix") '() "ok" 1 1 2 1 #b0001 0 (make-atomic-fxbox 0))))
            (check (car (fw.distill-rule! r0 1 2 #t)) => #t))
          ;; Advance epoch to 10 with bit 0b0010, then attempt lagging invalidation to epoch 3 with bit 0b0100
          (fw.invalidate-cone! 10 #b0010)
          (fw.invalidate-cone! 3 #b0100)
          (check (fastweight-store-dred-epoch fw-raw) => 10)
          (check (fastweight-store-invalidated-cone-mask fw-raw) => #b0110)
          ;; 6-actor stress: 3 distillers + 2 wait-free readers + 1 monotonic invalidator
          (let ((errs (make-atomic-fxbox 0)))
            (let ((ths
                   (let lp ((tid 0) (acc '()))
                     (if (fx>= tid 6)
                       acc
                       (lp (fx+ tid 1)
                           (cons
                             (spawn/name 'fw-store-storm
                               (lambda ()
                                 (with-catch
                                   (lambda (_e)
                                     (atomic-fxbox-fetch-add! errs 1 (memory-order relaxed)))
                                   (lambda ()
                                     (let iter ((k 0))
                                       (when (fx< k 30)
                                         (cond
                                          ((fx< tid 3)
                                           (let ((rule (make-symbolic-fast-weight-rule
                                                         (string-append "r-" (number->string tid) "-" (number->string k))
                                                         'coding-edit
                                                         (list (string-append "prompt-" (number->string tid)))
                                                         '() "ans"
                                                         (fx+ 2 (fxmodulo (fx+ (fx* tid 31) k) 20))
                                                         1 2 10 #b1000 0 (make-atomic-fxbox 0))))
                                             (fw.distill-rule! rule 1 2 #t)))
                                          ((fx< tid 5)
                                           (fw.match-prompt "prompt-1" 'coding-edit
                                                            (fastweight-store-dred-epoch fw-raw) 0)
                                           (fw.rule-count))
                                          (else
                                           (fw.invalidate-cone! (if (fx= (fxremainder k 2) 0) (fx+ 10 k) 4)
                                                                (fxarithmetic-shift-left 1 (fxmodulo k 4)))))
                                         (when (fx= (fxremainder k 5) 0) (thread-yield!))
                                         (iter (fx+ k 1))))))))
                             acc))))))
              (%join-all ths)
              (check (atomic-fxbox-ref errs (memory-order acquire)) => 0)
              (check (fx>= (fastweight-store-dred-epoch fw-raw) 38) => #t)
              (check (fx= (fxand (fastweight-store-invalidated-cone-mask fw-raw) #b1111) #b1111) => #t)
              (check (fx>= (fw.rule-count) 1) => #t))))))

    (test-case "Domain 3: Wait-free COW bounded cache miss race, overflow ownership & zero-leak conservation"
      (let ((cache (create-cow-bounded-cache 'test-cow-cap 8))
            (allocated (make-atomic-fxbox 0))
            (destroyed (make-atomic-fxbox 0))
            (owned-seen (make-atomic-fxbox 0)))
        (let ((ths
               (let lp ((tid 0) (acc '()))
                 (if (fx>= tid 6)
                   acc
                   (lp (fx+ tid 1)
                       (cons
                         (spawn/name 'cow-cache-storm
                           (lambda ()
                             (let iter ((k 0))
                               (when (fx< k 24)
                                 (let ((key (string-append "schema-" (number->string (fxmodulo k 14)))))
                                   (let-values (((val owned? _hit?)
                                                 (cow-cache-get-or-insert!
                                                   cache key
                                                   (lambda ()
                                                     (let ((id (atomic-fxbox-next-seq! allocated)))
                                                       (cons key id)))
                                                   (lambda (_v)
                                                     (atomic-fxbox-fetch-add! destroyed 1 (memory-order relaxed))))))
                                     (when owned?
                                       (atomic-fxbox-fetch-add! owned-seen 1 (memory-order relaxed))
                                       (atomic-fxbox-fetch-add! destroyed 1 (memory-order relaxed)))))
                                 (when (fx= (fxremainder k 6) 0) (thread-yield!))
                                 (iter (fx+ k 1))))))
                         acc))))))
          (%join-all ths)
          (let ((alloc-n (atomic-fxbox-ref allocated (memory-order acquire)))
                (dest-n  (atomic-fxbox-ref destroyed (memory-order acquire)))
                (cached-n (cow-cache-length cache)))
            (check cached-n => 8)
            (check (fx> (atomic-fxbox-ref owned-seen (memory-order acquire)) 0) => #t)
            (check (fx+ cached-n dest-n) => alloc-n)))))

    (test-case "Domain 4: Negative-field checkpoint seal anti-aliasing, lstat symlink/oversize guard & locked KDT snapshots"
      ;; 4A. Reject negative fields and cursor > target on save
      (let ((p-valid (%mk-tmp-path "ckpt_valid.sexp"))
            (p-alias (%mk-tmp-path "ckpt_neg_alias.sexp"))
            (p-sym   (%mk-tmp-path "ckpt_symlink.sexp"))
            (p-big   (%mk-tmp-path "ckpt_oversize.sexp"))
            (p-kdt   (%mk-tmp-path "kdt_profile.sexp"))
            (p-ksym  (%mk-tmp-path "kdt_symlink.sexp")))
        (try
          (let ((save-neg-rejected?
                 (with-catch (lambda (_) #t)
                   (lambda () (continuation-checkpoint-save! p-valid 1 -5 64 10 2 54 99) #f)))
                (save-cursor-gt-rejected?
                 (with-catch (lambda (_) #t)
                   (lambda () (continuation-checkpoint-save! p-valid 1 80 64 10 2 0 99) #f))))
            (check save-neg-rejected? => #t)
            (check save-cursor-gt-rejected? => #t))
          ;; Valid save & load round-trip
          (let ((seal (continuation-checkpoint-save! p-valid 2 16 64 16 4 48 12345)))
            (check (valid-exact-u32? seal) => #t)
            (let ((ld (continuation-checkpoint-load p-valid)))
              (check (pair? ld) => #t)
              (check (cdr (assq 'cursor-tok ld)) => 16)
              (check (cdr (assq 'seal-verified ld)) => #t)))
          ;; Crafted negative-field seal-alias attack (identical clamped FNV-1a seal as 0!) MUST be rejected
          (let* ((zero-seal (continuation-cut-fnv1a-seal '(1 0 0 64 0 0 64 0)))
                 (evil-rec  (list 'kont-idwr-continuation-cut-v1 '(1 0 -999 64 0 0 64 0) zero-seal)))
            (call-with-output-file (list path: p-alias truncate: #t)
              (lambda (p) (write evil-rec p) (newline p)))
            (check (continuation-checkpoint-load p-alias) => #f))
          ;; Symlink attack MUST fail closed via lstat
          (%safe-rm p-sym)
          (create-symbolic-link p-valid p-sym)
          (check (continuation-checkpoint-load p-sym) => #f)
          ;; Oversize (> 65536 bytes) file MUST fail closed BEFORE reading
          (call-with-output-file (list path: p-big truncate: #t)
            (lambda (p) (display (make-string 70000 #\a) p)))
          (check (continuation-checkpoint-load p-big) => #f)
          ;; 4B. Locked tear-free Pareto KDT profile save/load + 6-actor concurrent calibrate/snapshot storm
          (let* ((init-segs (vector (create-kdt-segment 1 4096 #t 500)
                                    (create-kdt-segment 2 4096 #t 600)))
                 (tbl (start-pareto-kdt-governor! (create-pareto-kdt-table "metal" init-segs #t)))
                 (errs (make-atomic-fxbox 0)))
            (try
              (let ((ths
                     (let lp ((tid 0) (acc '()))
                       (if (fx>= tid 6)
                         acc
                         (lp (fx+ tid 1)
                             (cons
                               (spawn/name 'kdt-storm-actor
                                 (lambda ()
                                   (with-catch
                                     (lambda (_e)
                                       (atomic-fxbox-fetch-add! errs 1 (memory-order relaxed)))
                                     (lambda ()
                                       (let iter ((k 0))
                                         (when (fx< k 15)
                                           (cond
                                            ((fx< tid 2)
                                             (pareto-kdt-admit-candidate!
                                               tbl (fxmodulo k 2) (fx+ 10 k) 2048 #t
                                               (fxmax 50 (fx- 490 (fx* k 10)))))
                                            ((fx< tid 4)
                                             (let ((snap (governor-snapshot tbl)))
                                               (when (and (vector? snap) (fx= (vector-ref snap 0) 1))
                                                 (let ((sv (vector-ref snap 2)))
                                                   (let chk ((i 0))
                                                     (when (fx< i (vector-length sv))
                                                       (unless (vector-ref (vector-ref sv i) 2)
                                                         (atomic-fxbox-fetch-add! errs 1 (memory-order relaxed)))
                                                       (chk (fx+ i 1))))))))
                                            (else
                                             (pareto-kdt-save-profile! tbl p-kdt)))
                                           (when (fx= (fxremainder k 5) 0) (thread-yield!))
                                           (iter (fx+ k 1))))))))
                               acc))))))
                (%join-all ths)
                (check (atomic-fxbox-ref errs (memory-order acquire)) => 0)
                ;; Symlink load into fresh table MUST reject (0 applied) while regular file succeeds
                (%safe-rm p-ksym)
                (create-symbolic-link p-kdt p-ksym)
                (let ((fresh (create-pareto-kdt-table "metal"
                               (vector (create-kdt-segment 1 4096 #t 900)
                                       (create-kdt-segment 2 4096 #t 900)) #t)))
                  (check (pareto-kdt-load-profile! fresh p-ksym) => 0)
                  (check (fx>= (pareto-kdt-load-profile! fresh p-kdt) 1) => #t)))
              (finally (stop-pareto-kdt-governor! tbl))))
          (finally
            (%safe-rm p-valid) (%safe-rm p-alias) (%safe-rm p-sym)
            (%safe-rm p-big) (%safe-rm p-kdt) (%safe-rm p-ksym)))))

    (test-case "Domain 5 & 6: Synchronized mode-selector, wait-free unique sequences & fail-closed formal verifiers"
      ;; 5. Wait-free unique sequence allocation across 6 actors x 200 calls = 1200 unique positive ints
      (let ((seq-box (make-atomic-fxbox 0))
            (seen (make-hash-table))
            (seen-mu (make-mutex 'test-seq-seen))
            (dup-cnt (make-atomic-fxbox 0)))
        (let ((ths
               (let lp ((tid 0) (acc '()))
                 (if (fx>= tid 6)
                   acc
                   (lp (fx+ tid 1)
                       (cons
                         (spawn/name 'seq-storm-actor
                           (lambda ()
                             (let ((local '()))
                               (let iter ((k 0))
                                 (when (fx< k 200)
                                   (set! local (cons (atomic-fxbox-next-seq! seq-box) local))
                                   (iter (fx+ k 1))))
                               (for-each
                                 (lambda (v)
                                   (when (fx<= v 0)
                                     (atomic-fxbox-fetch-add! dup-cnt 1 (memory-order relaxed))))
                                 local)
                               (with-owned-mutex-wait seen-mu
                                 (for-each
                                   (lambda (v)
                                     (when (hash-get seen v)
                                       (atomic-fxbox-fetch-add! dup-cnt 1 (memory-order relaxed)))
                                     (hash-put! seen v #t))
                                   local)))))
                         acc))))))
          (%join-all ths)
          (check (atomic-fxbox-ref dup-cnt (memory-order acquire)) => 0)
          (check (hash-length seen) => 1200)))
      ;; 6A. Mode-selector concurrent cleanup/reset/metrics storm
      (let ((errs (make-atomic-fxbox 0)))
        (let ((ths
               (let lp ((tid 0) (acc '()))
                 (if (fx>= tid 6)
                   acc
                   (lp (fx+ tid 1)
                       (cons
                         (spawn/name 'mode-sel-storm
                           (lambda ()
                             (with-catch
                               (lambda (_e)
                                 (atomic-fxbox-fetch-add! errs 1 (memory-order relaxed)))
                               (lambda ()
                                 (let iter ((k 0))
                                   (when (fx< k 30)
                                     (cleanup-req-mode-state! (string-append "req-" (number->string (fxmodulo k 8))))
                                     (let ((m (mode-selector-metrics)))
                                       (unless (and (hash-table? m)
                                                    (fl>= (hash-ref m "select_us_total") 0.0))
                                         (atomic-fxbox-fetch-add! errs 1 (memory-order relaxed))))
                                     (when (and (fx= tid 0) (fx= (fxremainder k 10) 0))
                                       (reset-mode-selector-stats!))
                                     (iter (fx+ k 1))))))))
                         acc))))))
          (%join-all ths)
          (check (atomic-fxbox-ref errs (memory-order acquire)) => 0)))
      ;; 6B. Fail-closed formal verifiers reject negative/invalid telemetry without spawning subprocess
      (let ((sv (make-formal-sysml-oracle-verifier 1))
            (cv (make-formal-cbmc-oracle-verifier 1)))
        (let ((r1 (sv "b0" -1 "m0" '((total-tokens . 10) (total-ple-lookups . 5) (total-nan-inf . 0))))
              (r2 (cv "b0" 1 "m0" '((total-tokens . -3) (total-ple-lookups . 5) (total-nan-inf . 0)))))
          (check (cdr (assq 'passed r1)) => #f)
          (check (cdr (assq 'sysml-subprocs r1)) => 0)
          (check (cdr (assq 'passed r2)) => #f)
          (check (cdr (assq 'cbmc-subprocs r2)) => 0)))
      ;; 6C. EpistemicExecutionBackbone create + close exact-once under owned-mutex guard
      (let ((bb (epistemic-backbone-create)))
        (check (epistemic-backbone-closed? bb) => #f)
        (check (epistemic-backbone-close! bb) => #t)
        (check (epistemic-backbone-close! bb) => #f)
        (check (epistemic-backbone-closed? bb) => #t)))))
