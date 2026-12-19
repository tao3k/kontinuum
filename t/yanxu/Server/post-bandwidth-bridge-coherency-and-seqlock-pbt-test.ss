;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; `Server.scheduler-plane` / `Server.epistemic-plane` / `Server.http-plane`
;;; Coherency, Seqlock Still-Slab Slot Metadata, Epoch-Stamped L2 Distillation,
;;; Bridge-Scoped Observer Isolation & Actor-Fanout Atomic Telemetry Test Suite
;;; (`t/yanxu/Server/post-bandwidth-bridge-coherency-and-seqlock-pbt-test.ss`).

(import :std/test
        :std/interface
        :std/os/pid
        :std/sync/atomic
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/coherent-serving-lease-governor
        :tao3k/kontinuum/std/algorithms/turn-quiescent-config-governor
        :tao3k/kontinuum/std/algorithms/long-horizon-resumable-branch-governor
        :tao3k/kontinuum/runtime/emmu-kv/gambit-emmu-slab
        :tao3k/kontinuum/runtime/emmu-kv/features/short-circuit-serving/engine
        :tao3k/kontinuum/runtime/evolution/features/probationary-distiller/types
        :tao3k/kontinuum/runtime/evolution/features/probationary-distiller/distiller
        :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-slot-slab/slab
        :tao3k/kontinuum/runtime/residency/features/epistemic-serving-bridge/bridge
        :tao3k/kontinuum/server/http-plane/epistemic-short-circuit-adapter)

(export post-bandwidth-bridge-coherency-pbt-test
        post-bandwidth-bridge-fanout-and-isolation-test)

(def (%mk-tmp-dir (tag : :string)) => :string
  (let ((d (string-append "/tmp/kont_pblbc_" tag "_" (number->string (getpid)) "_"
                          (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000000.0)))))))
    (create-directory* d)
    d))

(def (%rm-rf-dir! (dir : :string))
  (with-catch (lambda (_e) #f)
    (lambda ()
      (when (file-exists? dir)
        (for-each (lambda (f)
                    (with-catch (lambda (_e) #f)
                      (lambda () (delete-file (string-append dir "/" f)))))
                  (directory-files dir))
        (delete-directory dir)))))

(define-algorithm-spec PostBandwidthSlotSlabCoherencySpec. [AlgorithmVerificationSpec.]
  (engine: CoherentServingLeaseEngine.)
  (feature: 'coherent-serving-lease-governor)
  (zero-ulp?: #t)

  (properties
    ;; BitemporalCausalCone: Mutated reverify permanently tombstones pre-mutation
    ;; slots intersecting the mutated bit while preserving 100% of disjoint-cone slots.
    (property "mutated-reverify-zero-zombie-and-disjoint-preservation" (spec)
      (trials: 64)
      (seed: 42001)
      ((b-mut  (gen-fixnum-range 0 24))
       (b-keep (gen-fixnum-range 25 50))
       (ph-m   (gen-fixnum-range 1000 40000))
       (ph-k   (gen-fixnum-range 50000 90000)))
      (let* ((dir (%mk-tmp-dir "zmb"))
             (br  (epistemic-bridge-create 32 28000 #f dir))
             (cm-m (fxarithmetic-shift-left 1 b-mut))
             (cm-k (fxarithmetic-shift-left 1 b-keep)))
        (unwind-protect
          (begin
            (epistemic-boot-serving-plane! br 1 #f)
            (let* ((s-m (epistemic-install-short-circuit! br ph-m 11 cm-m (lambda (_c) "mut-old") 1 1 0 0 0 0 #t))
                   (s-k (epistemic-install-short-circuit! br ph-k 11 cm-k (lambda (_c) "keep-ok") 2 2 1 0 0 0 #t))
                   (h0-m (epistemic-try-http-short-circuit-val! br ph-m 11 cm-m #t "q"))
                   (h0-k (epistemic-try-http-short-circuit-val! br ph-k 11 cm-k #t "q"))
                   ;; Mutated reverify directly stamps bit-epochs[b-mut] without wiping slot s-m from TLB!
                   (rev-ok? (epistemic-reverify-cone! br cm-m #t #t))
                   (h1-m (epistemic-try-http-short-circuit-val! br ph-m 11 cm-m #t "q"))
                   (h1-k (epistemic-try-http-short-circuit-val! br ph-k 11 cm-k #t "q"))
                   (zblks (epistemic-slot-slab-zombie-blocks (epistemic-bridge-slot-slab br))))
              (and (fx= s-m 0) (fx= s-k 1)
                   (equal? h0-m "mut-old") (equal? h0-k "keep-ok")
                   rev-ok?
                   (not h1-m) (fx>= zblks 1)
                   (equal? h1-k "keep-ok"))))
          (%rm-rf-dir! dir))))

    ;; EpochStampedDistillation: In-flight L2 completion callback captured BEFORE a
    ;; mutated reverify or semantic policy reload MUST be rejected on completion.
    (property "epoch-stamped-l2-callback-blocks-stale-promotion" (spec)
      (trials: 32)
      (seed: 42002)
      ((b-cone (gen-fixnum-range 0 40))
       (tok    (gen-fixnum-range 100 9999)))
      (let* ((dir (%mk-tmp-dir "l2cb"))
             (br  (epistemic-bridge-create 32 28000 #f dir))
             (prompt (string-append "deterministic-query-" (number->string tok)))
             (cmask  (fxarithmetic-shift-left 1 b-cone))
             (req-obj (hash ("epistemic_cone_mask" cmask))))
        (unwind-protect
          (begin
            (epistemic-boot-serving-plane! br 1 #f)
            (probationary-distiller-set-k! (epistemic-bridge-distiller br) 1)
            ;; Capture callback at world-epoch=1, policy-epoch=1 BEFORE mutation!
            (let ((cb (make-epistemic-l2-distill-callback prompt "contract-a" 0.0 1 #f req-obj br)))
              ;; Mutate + mutated-reverify while L2 is in flight (dirty clears back to 0!)
              (epistemic-reverify-cone! br cmask #t #t)
              ;; Now stale L2 finishes: callback MUST reject promotion!
              (cb 'stop "stale-pre-mutation-answer")
              (let-values (((hit? _st _pl _meta)
                            (evaluate-epistemic-http-short-circuit
                              br "req-1" "m" #t prompt "contract-a" 0.0 1 #f req-obj)))
                (and (procedure? cb)
                     (not hit?)
                     (fx= (atomic-fxbox-ref (epistemic-bridge-l2-auto-promotions br)
                                            (memory-order acquire))
                          0)))))
          (%rm-rf-dir! dir)))))

  (complexity
    (complexity-law "seqlock-slot-slab-read-is-o-const" (spec)
      (class: 'O-const)
      (sizes: (32 64 128 256))
      (setup: (n)
        (let ((ss (epistemic-slot-slab-create n)))
          (let lp ((i 0))
            (when (fx< i n)
              (epistemic-slot-slab-write-seqlock! ss i 1 1 1)
              (lp (fx+ i 1))))
          (cons ss (fxquotient n 2))))
      (op: (fx _n)
        (let ((ss (car fx)) (slot (cdr fx)))
          (let lp ((r 0) (acc 0))
            (if (fx>= r 250) acc
              (let-values (((ok? _seq cm _pe _we) (epistemic-slot-slab-read-seqlock ss slot)))
                (lp (fx+ r 1) (fx+ acc (if ok? cm 0))))))))
      (samples: 5)
      (max-slope: 0.45))))

(define-algorithm-test-suite post-bandwidth-bridge-coherency-pbt-test
  "Server.scheduler-plane Seqlock Slot-Slab & Epoch-Stamped L2 PBT + O(1)"
  PostBandwidthSlotSlabCoherencySpec.)

(def post-bandwidth-bridge-fanout-and-isolation-test
  (test-suite "Server.scheduler-plane Single-Source Turn-Quiescence, Bridge Isolation & Actor-Fanout Seqlock"
    (test-case "Single-source state sharing: active sp turn blocks bridge hot-reload & metrics match"
      (let* ((dir (%mk-tmp-dir "single"))
             (br  (epistemic-bridge-create 32 28000 #f dir))
             (sp  (epistemic-bridge-serving-plane br)))
        (unwind-protect
          (begin
            (epistemic-boot-serving-plane! br 1 #f)
            ;; Authoritative pointer identity across bridge and serving plane
            (check (eq? (epistemic-bridge-config-fence br)
                        (epistemic-serving-plane-config-fence sp)) => #t)
            (check (eq? (epistemic-bridge-effect-ledger br)
                        (epistemic-serving-plane-effect-ledger sp)) => #t)
            (check (eq? (epistemic-bridge-handoff-firewall br)
                        (epistemic-serving-plane-handoff-firewall sp)) => #t)
            (check (eq? (epistemic-bridge-long-horizon br)
                        (epistemic-serving-plane-coord sp)) => #t)
            ;; StillSlabIface compliance on monolithic 128B slot-slab
            (let* ((ss (epistemic-bridge-slot-slab br))
                   (iface (cast StillSlabIface ss)))
              (check (StillSlabIface? iface) => #t)
              (check (fx= (StillSlabIface-pad-words iface) 15) => #t)
              (check (fx= (StillSlabIface-stride-words iface) 16) => #t))
            ;; Open a live turn on `sp` -> `epistemic-hot-reload-config!` MUST defer/block!
            (check (epistemic-serving-plane-open-turn! sp) => #t)
            (let ((st-mid (epistemic-hot-reload-config! br #f 2 4)))
              (check (not (eq? st-mid 'applied)) => #t)
              (check (fx= (coherent-lease-policy-epoch (epistemic-bridge-lease-slab br)) 1) => #t))
            ;; Close think & turn on bridge -> reload now succeeds and metrics reflect unified live gen!
            (check (epistemic-close-think! br) => #t)
            (check (epistemic-close-turn! br) => #t)
            (check (epistemic-hot-reload-config! br #f 2 4) => 'applied)
            (let ((met (epistemic-metrics-payload br))
                  (spm (epistemic-serving-plane-metrics sp 1.0)))
              (check (hash-ref met "unified_slabs_coherent") => #t)
              (check (hash-ref met "config_live_gen") => (.@ spm config-live-gen))
              (check (fx= (hash-ref met "config_policy_epoch") 2) => #t)))
          (%rm-rf-dir! dir))))

    (test-case "Bridge-scoped observer isolation: Bridge A mutation/reload never leaks to Bridge B"
      (let* ((dirA (%mk-tmp-dir "isoA"))
             (dirB (%mk-tmp-dir "isoB"))
             (brA  (epistemic-bridge-create 32 28000 #f dirA))
             (brB  (epistemic-bridge-create 32 28000 #f dirB))
             (evA  '())
             (evB  '()))
        (unwind-protect
          (begin
            (epistemic-boot-serving-plane! brA 1 #f)
            (epistemic-boot-serving-plane! brB 1 #f)
            (epistemic-register-bridge-observer! brA 'obs-a (lambda (op _m _f _e) (set! evA (cons op evA))))
            (epistemic-register-bridge-observer! brB 'obs-b (lambda (op _m _f _e) (set! evB (cons op evB))))
            (epistemic-on-fact-mutation! brA "fact:tenant-a" #f)
            (epistemic-reverify-cone! brA (fact-id->cone-mask "fact:tenant-a") #t #t)
            (epistemic-hot-reload-config! brA #f 2 4)
            (check (member 'retract evA) => (member 'retract evA))
            (check (not (not (member 'retract evA))) => #t)
            (check (not (not (member 'reverify-mutated evA))) => #t)
            (check (not (not (member 'policy-bump evA))) => #t)
            ;; Bridge B observer received ZERO events from Bridge A!
            (check (null? evB) => #t)
            (epistemic-unregister-bridge-observer! brA 'obs-a)
            (epistemic-unregister-bridge-observer! brB 'obs-b))
          (begin (%rm-rf-dir! dirA) (%rm-rf-dir! dirB)))))

    (test-case "Actor-Fanout concurrent seqlock slot-slab stress & atomic telemetry conservation"
      (let* ((dir (%mk-tmp-dir "fanout"))
             (br  (epistemic-bridge-create 32 28000 #f dir))
             (sp  (epistemic-bridge-serving-plane br))
             (ss  (epistemic-bridge-slot-slab br))
             (torn-box (make-atomic-fxbox 0))
             (reads-box (make-atomic-fxbox 0))
             (stop-box (make-atomic-fxbox 0)))
        (unwind-protect
          (begin
            (epistemic-boot-serving-plane! br 1 #f)
            ;; Writer thread writes coherent triples (cm=v, pe=v, we=v);
            ;; 3 concurrent reader threads verify ZERO torn triples under Actor-Fanout!
            (epistemic-slot-slab-write-seqlock! ss 0 1 1 1)
            (let* ((writer
                    (spawn
                      (lambda ()
                        (let lp ((i 1))
                          (when (fx<= i 4000)
                            (epistemic-slot-slab-write-seqlock! ss 0 i i i)
                            (lp (fx+ i 1))))
                        (atomic-fxbox-set! stop-box 1 (memory-order release)))))
                   (mk-reader
                    (lambda ()
                      (spawn
                        (lambda ()
                          (let lp ((k 0))
                            (when (or (fx< k 1000)
                                      (fx= (atomic-fxbox-ref stop-box (memory-order acquire)) 0))
                              (let-values (((ok? _seq cm pe we) (epistemic-slot-slab-read-seqlock ss 0)))
                                (when ok?
                                  (atomic-fxbox-fetch-add! reads-box 1 (memory-order relaxed))
                                  (unless (and (fx= cm pe) (fx= pe we))
                                    (atomic-fxbox-fetch-add! torn-box 1 (memory-order relaxed)))))
                              (lp (fx+ k 1))))))))
                   (r1 (mk-reader))
                   (r2 (mk-reader))
                   (r3 (mk-reader)))
              (thread-join! writer)
              (thread-join! r1)
              (thread-join! r2)
              (thread-join! r3)
              (check (fx= (atomic-fxbox-ref torn-box (memory-order acquire)) 0) => #t)
              (check (fx> (atomic-fxbox-ref reads-box (memory-order acquire)) 1000) => #t))
            ;; Atomic fan-out telemetry conservation across 4 threads x 500 handle-fast! misses = exact 2000!
            (let* ((base-tot (.@ (epistemic-serving-plane-metrics sp 1.0) total-reqs))
                   (mk-worker
                    (lambda ()
                      (spawn
                        (lambda ()
                          (let lp ((i 0))
                            (when (fx< i 500)
                              (epistemic-serving-plane-handle-fast!
                                sp 999999 7 7 1 (fwht-pack-five-lanes (make-u8vector 32 0)) #f "q")
                              (lp (fx+ i 1))))))))
                   (w1 (mk-worker)) (w2 (mk-worker)) (w3 (mk-worker)) (w4 (mk-worker)))
              (thread-join! w1) (thread-join! w2) (thread-join! w3) (thread-join! w4)
              (let ((after-tot (.@ (epistemic-serving-plane-metrics sp 1.0) total-reqs)))
                (check (fx= (fx- after-tot base-tot) 2000) => #t))))
          (%rm-rf-dir! dir))))))
