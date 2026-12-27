;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Preemptive Zero-GC `SRFI-226` One-Shot Micro-Quantum Scheduler &
;;; Open-Ended Four-Dimensional Pareto Quiescent Proof-Carrying Evolution Governor
;;; (`runtime/beyond-transformer/micro-quantum-pareto-governor.ss`).
;;; Direct pure-Scheme realization of `BeyondTransformerEdvm/PreemptiveMicroQuantumAndOpenEvolution.lean`
;;; (`PMQE-1a`, `PMQE-1b`, `PMQE-F1a`, `PMQE-F1b`, `PMQE-2a`, `PMQE-2b`, `PMQE-3`).

(import :std/sync/atomic
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/std/telemetry/objects
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 active-formal-proof-kernel-capability formal-proof-kernel-attest-digest
                 formal-proof-kernel-linearize-inheritance formal-proof-kernel-pending-mask
                 formal-proof-kernel-close-pending-mask)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!))

(export
  default-micro-quantum-pareto-telemetry-sink reset-micro-quantum-pareto-metrics! micro-quantum-pareto-metrics
  (struct-out micro-quantum-config) (struct-out micro-quantum-receipt)
  mq-srfi226-interactive-wait-us mq-monolithic-wait-us mq-heavy-copy-wait-us
  run-preemptive-micro-quantum-schedule!
  (struct-out evolution-cost-vector) (struct-out evolution-envelope)
  (struct-out pareto-evolution-verdict) (struct-out open-pareto-governor)
  evolution-vector-admissible? pareto-componentwise-le? pareto-strictly-better?
  pareto-headroom-above-floor? next-step-toward-shannon-floor
  pareto-governor-create pareto-governor-enter-wave! pareto-governor-exit-wave!
  pareto-governor-in-flight-waves pareto-governor-active-state pareto-governor-propose-evolution!)

(declare (block) (standard-bindings) (extended-bindings))

(def default-micro-quantum-pareto-telemetry-sink
  (make-still-telemetry-sink
    8 '(mq-quanta-executed mq-srfi226-yields mq-interactive-decodes mq-copied-tensor-bytes
        pareto-evolutions-committed pareto-regressions-rejected pareto-toctou-rejected pareto-midwave-rejected)))

(def (%mqp-tel-add! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-micro-quantum-pareto-telemetry-sink slot delta))
  (void))

(def (%mqp-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-micro-quantum-pareto-telemetry-sink slot))) s))

(def (reset-micro-quantum-pareto-metrics!) => :void
  (telemetry-sink-reset! default-micro-quantum-pareto-telemetry-sink) (void))

(def (micro-quantum-pareto-metrics) => :list
  (list (cons 'mq-quanta-executed (%mqp-tel-ref 0))          (cons 'mq-srfi226-yields (%mqp-tel-ref 1))
        (cons 'mq-interactive-decodes (%mqp-tel-ref 2))      (cons 'mq-copied-tensor-bytes (%mqp-tel-ref 3))
        (cons 'pareto-evolutions-committed (%mqp-tel-ref 4)) (cons 'pareto-regressions-rejected (%mqp-tel-ref 5))
        (cons 'pareto-toctou-rejected (%mqp-tel-ref 6))      (cons 'pareto-midwave-rejected (%mqp-tel-ref 7))))

;; ── 1. Law `PMQE-1`: Zero-GC `SRFI-226` One-Shot Micro-Quantum Preemption ───

(defstruct micro-quantum-config
  ((quantum-cap-us : :fixnum) (srfi226-switch-us : :fixnum)
   (heavy-copy-switch-us : :fixnum) (interactive-slo-cap-us : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/beyond-transformer#micro-quantum-config)

(defstruct micro-quantum-receipt
  ((hydration-exact-0ulp? : :boolean) (dst-pinned-eq? : :boolean)
   (quanta-executed : :fixnum) (continuation-yields : :fixnum) (decode-waves-interleaved : :fixnum)
   (max-interactive-wait-us : :fixnum) (monolithic-wait-us : :fixnum) (heavy-copy-wait-us : :fixnum)
   (meets-interactive-slo? : :boolean) (dominates-monolithic-and-copy? : :boolean)
   (preempt-copied-bytes : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/beyond-transformer#micro-quantum-receipt)

(def (mq-srfi226-interactive-wait-us (cfg : micro-quantum-config) (arrival-offset-us : :fixnum)) => :fixnum
  (using (c cfg :- micro-quantum-config)
    (fx+ (fx- c.quantum-cap-us (fxmin c.quantum-cap-us (fxmax 0 arrival-offset-us))) c.srfi226-switch-us)))

(def (mq-monolithic-wait-us (total-hydration-us : :fixnum) (arrival-offset-us : :fixnum)) => :fixnum
  (let ((tot (fxmax 0 total-hydration-us)))
    (fx- tot (fxmin tot (fxmax 0 arrival-offset-us)))))

(def (mq-heavy-copy-wait-us (cfg : micro-quantum-config) (arrival-offset-us : :fixnum)) => :fixnum
  (using (c cfg :- micro-quantum-config)
    (fx+ (fx- c.quantum-cap-us (fxmin c.quantum-cap-us (fxmax 0 arrival-offset-us))) c.heavy-copy-switch-us)))

(def (%f32vector-0ulp-equal? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0))
           (cond ((fx>= i n) #t) ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1))) (else #f))))))

(def (run-preemptive-micro-quantum-schedule!
       (cfg : micro-quantum-config) (src : :f32vector) (dst : :f32vector)
       (total-hydration-us : :fixnum) (arrival-offset-us : :fixnum)
       (decode-thunk : :procedure)) => micro-quantum-receipt
  (using (c cfg :- micro-quantum-config)
    (let ((len (f32vector-length src)))
      (unless (fx= len (f32vector-length dst))
        (error "run-preemptive-micro-quantum-schedule!: src/dst length mismatch" len (f32vector-length dst)))
      (let* ((q-cap      (fxmax 1 c.quantum-cap-us))
             (tot-us     (fxmax q-cap total-hydration-us))
             (n-quanta   (fxmax 1 (fxquotient (fx+ tot-us (fx- q-cap 1)) q-cap)))
             (chunk-len  (fxmax 1 (fxquotient (fx+ (fxmax 1 len) (fx- n-quanta 1)) n-quanta)))
             (ptok       (make-prompt-token 'edvm-pmqe-micro-quantum))
             (dst0       dst)
             (quanta-run 0)
             (yields     0)
             (decodes    0)
             (decode-ran-at-first-yield? #f)
             (init-step
               (call-with-control-prompt
                 ptok
                 (lambda ()
                   (let qlp ((q 0))
                     (let* ((lo (fxmin len (fx* q chunk-len)))
                            (hi (if (fx= (fx+ q 1) n-quanta) len (fxmin len (fx* (fx+ q 1) chunk-len)))))
                       (let ilp ((i lo))
                         (when (fx< i hi)
                           (f32vector-set! dst i (f32vector-ref src i))
                           (ilp (fx+ i 1))))
                       (set! quanta-run (fx+ quanta-run 1))
                       (if (fx< (fx+ q 1) n-quanta)
                         (begin
                           (shift-one-shot-to-control-prompt ptok (lambda (k _p) (cons 'quantum-yield k)))
                           (qlp (fx+ q 1)))
                         (cons 'hydration-complete dst)))))
                 (lambda (x) x))))
        (let tramp ((step init-step))
          (cond
            ((and (pair? step) (eq? (car step) 'quantum-yield))
             (set! yields (fx+ yields 1))
             (when (fx= decodes 0)
               (decode-thunk)
               (set! decodes 1)
               (set! decode-ran-at-first-yield? (fx= quanta-run 1)))
             (tramp ((:- (cdr step) :procedure) 'resume)))
            (else
             (when (fx= decodes 0)
               (decode-thunk)
               (set! decodes 1)
               (set! decode-ran-at-first-yield? #t))
             (let* ((final-dst   (:- (cdr step) :f32vector))
                    (pinned-eq?  (eq? final-dst dst0))
                    (copied-b    (if pinned-eq? 0 (fx* len 4)))
                    (exact-0ulp? (and decode-ran-at-first-yield? (%f32vector-0ulp-equal? src final-dst)))
                    (wait-us     (mq-srfi226-interactive-wait-us cfg arrival-offset-us))
                    (mono-us     (mq-monolithic-wait-us tot-us arrival-offset-us))
                    (copy-us     (mq-heavy-copy-wait-us cfg arrival-offset-us))
                    (slo-ok?     (fx<= wait-us c.interactive-slo-cap-us))
                    (dom-ok?     (and (fx< wait-us mono-us) (fx< wait-us copy-us))))
               (%mqp-tel-add! 0 quanta-run) (%mqp-tel-add! 1 yields)
               (%mqp-tel-add! 2 decodes)    (%mqp-tel-add! 3 copied-b)
               (make-micro-quantum-receipt
                 exact-0ulp? pinned-eq? quanta-run yields decodes
                 wait-us mono-us copy-us slo-ok? dom-ok? copied-b)))))))))

;; ── 2. Law `PMQE-2 & PMQE-3`: Open-Ended 4D Strict Pareto Quiescent Governor ─

(defstruct evolution-cost-vector
  ((ordered-spine-0ulp? : :boolean) (tail-wait-us : :fixnum)
   (dram-bytes : :fixnum) (energy-uj : :fixnum) (risk-mnats : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/beyond-transformer#evolution-cost-vector)

(defstruct evolution-envelope
  ((slo-cap-us : :fixnum) (dram-cap-bytes : :fixnum) (energy-cap-uj : :fixnum) (tau-cert-mnats : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/beyond-transformer#evolution-envelope)

(defstruct pareto-evolution-verdict
  ((admitted? : :boolean) (reason : :symbol) (generation : :fixnum) (pending-mask : :fixnum)
   (cert-mask : :fixnum) (verified-digest : :string) (proof-marshaled-bytes : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/beyond-transformer#pareto-evolution-verdict)

(defstruct open-pareto-governor
  ((envelope : evolution-envelope) (seqlock-af : AtomicFxBox) (in-flight-waves-af : AtomicFxBox)
   (active-state-box : :t) (cert-mask-af : AtomicFxBox) (full-mask : :fixnum)
   (commits-af : AtomicFxBox) (regressions-af : AtomicFxBox) (toctou-af : AtomicFxBox) (midwave-af : AtomicFxBox))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/beyond-transformer#open-pareto-governor)

(def (evolution-vector-admissible? (env : evolution-envelope) (v : evolution-cost-vector)) => :boolean
  (using ((e env :- evolution-envelope) (x v :- evolution-cost-vector))
    (and x.ordered-spine-0ulp?
         (fx>= x.tail-wait-us 0) (fx<= x.tail-wait-us e.slo-cap-us)
         (fx>= x.dram-bytes 0)   (fx<= x.dram-bytes e.dram-cap-bytes)
         (fx>= x.energy-uj 0)    (fx<= x.energy-uj e.energy-cap-uj)
         (fx>= x.risk-mnats 0)   (fx<= x.risk-mnats e.tau-cert-mnats))))

(def (pareto-componentwise-le? (lo : evolution-cost-vector) (hi : evolution-cost-vector)) => :boolean
  (using ((a lo :- evolution-cost-vector) (b hi :- evolution-cost-vector))
    (and (fx<= a.tail-wait-us b.tail-wait-us) (fx<= a.dram-bytes b.dram-bytes)
         (fx<= a.energy-uj b.energy-uj)       (fx<= a.risk-mnats b.risk-mnats))))

(def (pareto-strictly-better? (cand : evolution-cost-vector) (curr : evolution-cost-vector)) => :boolean
  (using ((c cand :- evolution-cost-vector) (u curr :- evolution-cost-vector))
    (and c.ordered-spine-0ulp? u.ordered-spine-0ulp? (pareto-componentwise-le? cand curr)
         (or (fx< c.tail-wait-us u.tail-wait-us) (fx< c.dram-bytes u.dram-bytes)
             (fx< c.energy-uj u.energy-uj)       (fx< c.risk-mnats u.risk-mnats)))))

(def (pareto-headroom-above-floor? (shannon-floor : evolution-cost-vector) (curr : evolution-cost-vector)) => :boolean
  (using ((f shannon-floor :- evolution-cost-vector) (u curr :- evolution-cost-vector))
    (and (pareto-componentwise-le? shannon-floor curr)
         (or (fx< f.tail-wait-us u.tail-wait-us) (fx< f.dram-bytes u.dram-bytes)
             (fx< f.energy-uj u.energy-uj)       (fx< f.risk-mnats u.risk-mnats)))))

(def (next-step-toward-shannon-floor (shannon-floor : evolution-cost-vector) (curr : evolution-cost-vector))
  => evolution-cost-vector
  (using ((f shannon-floor :- evolution-cost-vector) (u curr :- evolution-cost-vector))
    (cond
      ((fx< f.tail-wait-us u.tail-wait-us)
       (make-evolution-cost-vector u.ordered-spine-0ulp? (fx- u.tail-wait-us 1) u.dram-bytes u.energy-uj u.risk-mnats))
      ((fx< f.dram-bytes u.dram-bytes)
       (make-evolution-cost-vector u.ordered-spine-0ulp? u.tail-wait-us (fx- u.dram-bytes 1) u.energy-uj u.risk-mnats))
      ((fx< f.energy-uj u.energy-uj)
       (make-evolution-cost-vector u.ordered-spine-0ulp? u.tail-wait-us u.dram-bytes (fx- u.energy-uj 1) u.risk-mnats))
      ((fx< f.risk-mnats u.risk-mnats)
       (make-evolution-cost-vector u.ordered-spine-0ulp? u.tail-wait-us u.dram-bytes u.energy-uj (fx- u.risk-mnats 1)))
      (else curr))))

(def (pareto-governor-create (env : evolution-envelope) (initial-tag : :symbol)
                             (initial-vec : evolution-cost-vector) (full-mask : :fixnum)) => open-pareto-governor
  (unless (evolution-vector-admissible? env initial-vec)
    (error "pareto-governor-create: initial evolution vector breaches envelope" initial-vec))
  (make-open-pareto-governor
    env (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-box (list 0 initial-tag initial-vec)) (make-atomic-fxbox full-mask) full-mask
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)))

(def (pareto-governor-enter-wave! (gov : open-pareto-governor)) => :fixnum
  (using (g gov :- open-pareto-governor) (fx+ (atomic-fxbox-fetch-add! g.in-flight-waves-af 1) 1)))

(def (pareto-governor-exit-wave! (gov : open-pareto-governor)) => :fixnum
  (using (g gov :- open-pareto-governor)
    (let cas-lp ()
      (let* ((cur (atomic-fxbox-ref g.in-flight-waves-af)) (nxt (fxmax 0 (fx- cur 1))))
        (if (fx= (atomic-fxbox-compare-and-swap! g.in-flight-waves-af cur nxt (memory-order acquire-release)) cur)
          nxt (cas-lp))))))

(def (pareto-governor-in-flight-waves (gov : open-pareto-governor)) => :fixnum
  (using (g gov :- open-pareto-governor) (atomic-fxbox-ref g.in-flight-waves-af)))

(def (pareto-governor-active-state (gov : open-pareto-governor)) => :list
  (using (g gov :- open-pareto-governor)
    (let lp ((spins 0))
      (let ((s1 (atomic-fxbox-ref g.seqlock-af)))
        (if (not (fx= (fxand s1 1) 0))
          (begin (when (fx> spins 4) (host-thread-yield!)) (lp (fx+ spins 1)))
          (let* ((st (:- (atomic-box-ref g.active-state-box) :list))
                 (s2 (atomic-fxbox-ref g.seqlock-af)))
            (if (fx= s1 s2) st (lp (fx+ spins 1)))))))))

(def (pareto-governor-propose-evolution!
       (gov : open-pareto-governor) (cand-tag : :symbol) (cand-vec : evolution-cost-vector)
       (canonical-recipe : :string) (claimed-digest : :string) (c3-graph-or-handle : :t)
       (target-class : :string) (obl-table-or-masks : :t)
       (touched-mask : :fixnum) (discharged-mask : :fixnum)
       (proof-marshaled-bytes : :fixnum := 0)) => pareto-evolution-verdict
  (using (g gov :- open-pareto-governor)
    (let* ((cur-st   (pareto-governor-active-state gov))
           (cur-gen  (:- (car cur-st) :fixnum))
           (cur-vec  (:- (caddr cur-st) evolution-cost-vector))
           (inflight (pareto-governor-in-flight-waves gov))
           (cap-ok?  (and (active-formal-proof-kernel-capability) #t))
           (verified (if cap-ok? (formal-proof-kernel-attest-digest canonical-recipe) "")))
      (cond
        ((or (not cap-ok?) (not (fx= proof-marshaled-bytes 0))
             (fx= (string-length verified) 0) (not (string=? verified claimed-digest)))
         (atomic-fxbox-fetch-add! g.toctou-af 1) (%mqp-tel-add! 6 1)
         (make-pareto-evolution-verdict #f 'toctou-or-ipc-rejected cur-gen 0 0 verified proof-marshaled-bytes))
        ((not (fx= inflight 0))
         (atomic-fxbox-fetch-add! g.midwave-af 1) (%mqp-tel-add! 7 1)
         (make-pareto-evolution-verdict #f 'midwave-non-quiescent-rejected cur-gen 0 0 verified 0))
        ((or (not (evolution-vector-admissible? g.envelope cand-vec))
             (not (pareto-strictly-better? cand-vec cur-vec)))
         (atomic-fxbox-fetch-add! g.regressions-af 1) (%mqp-tel-add! 5 1)
         (make-pareto-evolution-verdict #f 'pareto-or-envelope-rejected cur-gen 0 0 verified 0))
        (else
         (let ((lin (formal-proof-kernel-linearize-inheritance target-class c3-graph-or-handle)))
           (if (not (and (pair? lin) (eq? (car lin) 'ok)))
             (begin (atomic-fxbox-fetch-add! g.regressions-af 1) (%mqp-tel-add! 5 1)
                    (make-pareto-evolution-verdict #f 'c3-precedence-inconsistent cur-gen 0 0 verified 0))
             (let* ((prev-cert (atomic-fxbox-ref g.cert-mask-af))
                    (pend      (formal-proof-kernel-pending-mask obl-table-or-masks touched-mask))
                    (recert    (formal-proof-kernel-close-pending-mask prev-cert g.full-mask pend discharged-mask)))
               (if (not (fx= recert g.full-mask))
                 (make-pareto-evolution-verdict #f 'obligation-closure-failed cur-gen pend recert verified 0)
                 (let acquire ()
                   (let ((s (atomic-fxbox-ref g.seqlock-af)))
                     (if (not (fx= (fxand s 1) 0))
                       (begin (host-thread-yield!) (acquire))
                       (if (not (fx= (atomic-fxbox-compare-and-swap!
                                       g.seqlock-af s (fx+ s 1) (memory-order acquire-release)) s))
                         (acquire)
                         (if (not (fx= (pareto-governor-in-flight-waves gov) 0))
                           (begin
                             (atomic-fxbox-set! g.seqlock-af (fx+ s 2) (memory-order release))
                             (atomic-fxbox-fetch-add! g.midwave-af 1) (%mqp-tel-add! 7 1)
                             (make-pareto-evolution-verdict #f 'midwave-non-quiescent-rejected cur-gen pend recert verified 0))
                           (let ((nxt-gen (fx+ cur-gen 1)))
                             (atomic-box-set! g.active-state-box (list nxt-gen cand-tag cand-vec) (memory-order release))
                             (atomic-fxbox-set! g.cert-mask-af recert (memory-order release))
                             (atomic-fxbox-set! g.seqlock-af (fx+ s 2) (memory-order release))
                             (atomic-fxbox-fetch-add! g.commits-af 1) (%mqp-tel-add! 4 1)
                             (make-pareto-evolution-verdict
                               #t 'pareto-evolution-committed nxt-gen pend recert verified 0))))))))))))))))
