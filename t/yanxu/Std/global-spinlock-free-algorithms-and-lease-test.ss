;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-Thread Concurrency & Seqlock/CLH-FIFO Stress Regression Suite for
;;; Global Repo-Wide SpinLock Elimination (`std/lease/ledger.ss` + all 10
;;; `std/algorithms/*.ss` stores under 8 concurrent workers).

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .o)
        :tao3k/kontinuum/std/lease/ledger
        :tao3k/kontinuum/std/lease/types
        :tao3k/kontinuum/std/algorithms/epistemic-decision-collapse
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
        :tao3k/kontinuum/std/algorithms/graph-diff-morphism
        :tao3k/kontinuum/std/algorithms/counterfactual-causal-refutation
        :tao3k/kontinuum/std/algorithms/proof-carrying-skill-cartridge
        :tao3k/kontinuum/std/algorithms/self-evolving-verifier
        :tao3k/kontinuum/std/algorithms/semantic-residual-transport
        :tao3k/kontinuum/std/algorithms/epistemic-silicon-synthesis
        :tao3k/kontinuum/std/algorithms/margin-certified-depth-exit
        :tao3k/kontinuum/std/algorithms/lowmem-energy-store)

(export global-spinlock-free-algorithms-and-lease-test)

(def (%run-parallel-workers (n : :fixnum) fn)
  (let ((ths (let lp ((i 0) (acc '()))
               (if (fx>= i n) acc
                 (let ((wid i))
                   (lp (fx+ i 1) (cons (spawn (lambda () (fn wid))) acc)))))))
    (for-each thread-join! ths)))

(def global-spinlock-free-algorithms-and-lease-test
  (test-suite "Global SpinLock-Free Std.Lease Seqlock & 10 Std.Algorithms CLH FIFO Gate Stress"

    (test-case "1. Std.Lease: 8-worker acquire/hibernate/rehydrate/release + concurrent lock-free seqlock readers"
      (let* ((lg     (make-lease-ledger (s64vector 2000 2000 2000 2000)))
             (rv     (s64vector 4 3 2 1))
             (hvec   (s64vector 2 1 1 0))
             (stop-b (make-atomic-fxbox 0))
             (ok-b   (make-atomic-fxbox 1))
             (reads  (make-atomic-fxbox 0))
             (rths   (let lp ((r 0) (acc '()))
                       (if (fx>= r 2) acc
                         (lp (fx+ r 1)
                             (cons (spawn
                                     (lambda ()
                                       (let loop ()
                                         (when (fx= (atomic-fxbox-ref stop-b (memory-order acquire)) 0)
                                           (unless (lease-ledger-conserved-fast? lg)
                                             (atomic-fxbox-set! ok-b 0 (memory-order release)))
                                           (atomic-fxbox-fetch-add! reads 1 (memory-order relaxed))
                                           (thread-yield!)
                                           (loop)))))
                                   acc))))))
        (%run-parallel-workers 6
          (lambda (wid)
            (let lp ((k 0))
              (when (fx< k 150)
                (let ((d (lease-ledger-acquire! lg (list 'w wid k) rv)))
                  (if (lease-decision-admitted? d)
                    (let ((h (lease-decision-handle d)))
                      (when (fx= (fxand k 3) 0)
                        (lease-ledger-hibernate! lg h hvec)
                        (lease-ledger-rehydrate! lg h))
                      ;; Concurrent double-release idempotency check
                      (let ((r1 (lease-ledger-release! lg h))
                            (r2 (lease-ledger-release! lg h)))
                        (unless (and r1 (not r2))
                          (atomic-fxbox-set! ok-b 0 (memory-order release)))))
                    (atomic-fxbox-set! ok-b 0 (memory-order release))))
                (lp (fx+ k 1))))))
        (atomic-fxbox-set! stop-b 1 (memory-order release))
        (for-each thread-join! rths)
        (check (atomic-fxbox-ref ok-b (memory-order acquire)) => 1)
        (check (fx> (atomic-fxbox-ref reads (memory-order acquire)) 0) => #t)
        (check (lease-ledger-active-count lg) => 0)
        (check (lease-ledger-conserved-fast? lg) => #t)
        (check (lease-ledger-conserved? lg) => #t)
        (check (s64vector-ref (lease-ledger-free-vector lg) 0) => 2000)
        (check (s64vector-ref (lease-ledger-leased-vector lg) 0) => 0)
        ;; List-form resource validation + exact hibernate/rehydrate reclaim-vector conservation
        (let ((d-bad (lease-ledger-acquire! lg 'neg-list '(-1 0 0 0)))
              (d-ok  (lease-ledger-acquire! lg 'pos-list '(4 3 2 1))))
          (check (lease-decision-admitted? d-bad) => #f)
          (check (lease-decision-admitted? d-ok) => #t)
          (let ((h (lease-decision-handle d-ok)))
            (check (lease-ledger-hibernate! lg h '(2 1 1 0)) => #t)
            (check (s64vector-ref (lease-ledger-leased-vector lg) 0) => 2)
            (check (lease-ledger-rehydrate! lg h) => #t)
            (check (s64vector-ref (lease-ledger-leased-vector lg) 0) => 4)
            (check (s64vector-ref (lease-ledger-free-vector lg) 0) => 1996)
            (check (lease-ledger-release! lg h) => #t)
            (check (s64vector-ref (lease-ledger-leased-vector lg) 0) => 0)
            (check (s64vector-ref (lease-ledger-free-vector lg) 0) => 2000)))
        ;; SinglePrimaryMutexLeasePolicy diagnostics on primary contention (aggressive finding L441)
        (let* ((plg (make-lease-ledger (s64vector 4 4) SinglePrimaryMutexLeasePolicy.))
               (p1  (lease-ledger-acquire! plg 'prim-1 '(1 0)))
               (p2  (lease-ledger-acquire! plg 'prim-2 '(1 0))))
          (check (lease-decision-admitted? p1) => #t)
          (check (lease-decision-admitted? p2) => #f)
          (check (pair? (assq 'single-primary-mutex-exceeded (lease-decision-diagnostics p2))) => #t)
          (check (lease-ledger-release! plg (lease-decision-handle p1)) => #t))
        ;; Dual policy+context headroom max-floor fusion (`%s64vec-max-floor`)
        ;; and negative conservation detection (`%ledger-conserved-vectors-ok?`)
        (let* ((hpol (.o (:: @ HeadroomProtectedLeasePolicy.)
                       headroom-floor-vec: (s64vector 20 10 0 0)))
               (hlg  (make-lease-ledger (s64vector 100 100 100 100) hpol))
               (ctx  (list (cons 'headroom-floor-vec (s64vector 10 30 0 0))))
               (d-d0 (lease-ledger-acquire! hlg 'breach-d0 (s64vector 85 0 0 0) #f ctx))
               (d-d1 (lease-ledger-acquire! hlg 'breach-d1 (s64vector 0 75 0 0) #f ctx))
               (d-ok (lease-ledger-acquire! hlg 'within-max (s64vector 80 70 0 0) #f ctx)))
          (check (lease-decision-admitted? d-d0) => #f)
          (check (lease-decision-admitted? d-d1) => #f)
          (check (lease-decision-admitted? d-ok) => #t)
          (check (lease-ledger-conserved-fast? hlg) => #t)
          (s64vector-set! (list-ref (struct->list hlg) 4) 0 999999)
          (check (lease-ledger-conserved-fast? hlg) => #f))))

    (test-case "2. EpistemicDecisionCollapse + SkillCartridgeBank: 8-worker CLH FIFO seals & imports"
      (let* ((dc   (epistemic-decision-collapse-create 256 0.90))
             (bank (skill-cartridge-bank-create 1 "iface-a" "gram-a" #xFF 9000 256))
             (ok-b (make-atomic-fxbox 1)))
        (skill-cartridge-bank-attach-collapse! bank dc)
        (%run-parallel-workers 8
          (lambda (wid)
            (let lp ((k 0))
              (when (fx< k 20)
                (let ((key (fx+ 100 (fx* wid 100) k)))
                  (epistemic-decision-collapse-seal! dc key 1 1 1 0 0.98 "ok" #f)
                  (let-values (((adm? _st _idx)
                                (skill-cartridge-bank-import!
                                  bank 1 "iface-a" "gram-a" #x0F 0 #t 1 key 1 0 9800 "ok" 1)))
                    (unless adm?
                      (atomic-fxbox-set! ok-b 0 (memory-order release)))))
                (lp (fx+ k 1))))))
        (check (atomic-fxbox-ref ok-b (memory-order acquire)) => 1)
        (check (epistemic-decision-collapse-safe? dc) => #t)))

    (test-case "3. ByzantineMesh + CCCR + SEV + SRT + ESJS + MCDE + Lowmem + GDM: 8-worker CLH FIFO stress"
      (let* ((mesh   (byzantine-mesh-create "node-stress" #xFF 1 256))
             (cccr   (cccr-store-create 256))
             (sev    (sev-store-create 256))
             (srt    (srt-store-create 4 64))
             (esjs   (esjs-store-create 128))
             (mcde   (mcde-store-create 8))
             (lowmem (lowmem-store-create))
             (gdm    (graph-diff-morphism-create 128))
             (scales (s64vector 2 3))
             (biases (s64vector 1 4)))
        (byzantine-mesh-begin-frame! mesh 0)
        (sev-seed-root-word! sev 0 #xFFFFFFFF)
        (srt-set-sym-pred! srt 0 42)
        (%run-parallel-workers 8
          (lambda (wid)
            (let lp ((k 0))
              (when (fx< k 10)
                (let ((id (fx+ (fx* wid 16) k)))
                  (byzantine-mesh-admit-pcm! mesh (fx+ 1000 id) #x0F 1 0 1 (lambda (_d _c _e) #t))
                  (cccr-mark-doomed-class! cccr id)
                  (cccr-gate-candidate-fast! cccr id 1 #f #f (fx+ 1 id))
                  (sev-compose-tactic-state! sev (fxand id 31) #t 'proposer 'endorser 5)
                  (srt-admit-scalar-frame! srt 0 42 0 128 256 4096 10)
                  (esjs-admit-kernel! esjs scales biases 2 6 7 64 0 8 16 8 10 1 #f #t #f)
                  (mcde-certify-and-record! mcde 8 100 0 10 50)
                  (lowmem-recalibrate-thermal! lowmem 15000))
                (lp (fx+ k 1))))))
        (graph-diff-recover-symbolic! gdm)
        (check (fx> (byzantine-mesh-popcount-fast mesh) 0) => #t)
        (check (fx= (srt-accepted-frames-fast srt) 80) => #t)
        (check (fx= (esjs-admitted-kernels-fast esjs) 80) => #t)
        (check (fx= (mcde-full-fallbacks-fast mcde) 80) => #t)
        (check (sev-safe? sev) => #t)
        (check (fx> (cdr (assq 'epoch (lowmem-telemetry lowmem))) 1) => #t)))))
