;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/epistemic-plane/mcone-stratum-driver
;;; Feature:   Platform-Agnostic Stratified Structural-DAG M-Cone Driver
;;;
;;; Orchestrates dependency-certified multi-stratum hole decoding over ANY
;;; hardware backend implementing `StratumWaveActuatorIface` (Metal, CUDA,
;;; Ascend, ROCm, Vulkan, or pure-Scheme mock/CPU):
;;;   - Under default strict sequential policy (`spec-parallelizable? = #f`),
;;;     executes every hole sequentially via `exec-sequential-step!`.
;;;   - Under explicit opt-in `spec-parallelizable? = #t` policy, executes
;;;     certified mutually-independent holes within each stratum via
;;;     `exec-parallel-wave!`, bounded strictly by the backend's hardware cap
;;;     (`<= 8` recurrent zero-blit, `<= 16` pure-attention).
;;;   - Between any non-terminal parallel stratum and stratum `k + 1`, executes
;;;     one mandatory canonical-order batched state reconcile prefill via
;;;     `reconcile-canonical-span!` so downstream strata observe bit-identical
;;;     canonical recurrent and KV state. Terminal strata perform zero reconcile.
;;;
;;; Strictly ZERO platform/vendor names, ZERO HTTP imports, ZERO C/FFI imports,
;;; ZERO `Any`, ZERO raw locks.

(import :std/interface
        (only-in :tao3k/kontinuum/runtime/residency/features/execution-residency/governor
                 exec-residency-live-mcone-stratum-width)
        "mcone-stratum-scheduler.ss")

(export
  ;; Platform-agnostic hardware actuator contract
  (interface-out StratumWaveActuatorIface)
  (struct-out closure-stratum-wave-actuator)
  make-closure-stratum-wave-actuator-iface

  ;; Task & execution receipt structs
  (struct-out mcone-stratum-hole-task)
  (struct-out mcone-stratum-run-receipt)

  ;; Platform-agnostic stratified DAG executor
  exec-stratified-mcone-dag!)

;; ============================================================================
;; 1. Platform-Agnostic Accelerator Contract (`StratumWaveActuatorIface`)
;; ============================================================================
;; Any compute backend implements these 5 minimal operations:
;;   - `has-recurrent-state?`  -> `#t` for hybrid recurrent (GDN/SSM), `#f` for pure attention
;;   - `max-parallel-holes`    -> hardware concurrency cap (`<= 8` recurrent, `<= 16` pure-attn)
;;   - `exec-sequential-step!` -> `(cons next-tok nan-flag)` exact single-token step
;;   - `exec-parallel-wave!`   -> `#(per-hole-results-vec wave-bytes)` where each entry
;;                                has `next-tok` at slot 1 (`-1` on error)
;;   - `reconcile-canonical-span!` -> `#(ok? next-tok chunks-run)` advancing canonical
;;                                KV/recurrent state across `toks-s32[0..n-toks)`
(interface StratumWaveActuatorIface
  (has-recurrent-state?) => :boolean
  (max-parallel-holes) => :fixnum
  (exec-sequential-step! in-tok step-seed) => :t
  (exec-parallel-wave! seed-tok hole-state hole-ids batch-n) => :vector
  (reconcile-canonical-span! toks-s32 n-toks run-final-lmhead?) => :vector)

(defstruct closure-stratum-wave-actuator
  ((recurrent?   : :boolean)
   (max-holes    : :fixnum)
   (seq-step-fn  : :procedure)
   (par-wave-fn  : :procedure)
   (reconcile-fn : :procedure))
  final: #t)

(implement StratumWaveActuatorIface closure-stratum-wave-actuator
  (has-recurrent-state?
    (lambda (self) (:- (closure-stratum-wave-actuator-recurrent? self) :boolean)))
  (max-parallel-holes
    (lambda (self) (:- (closure-stratum-wave-actuator-max-holes self) :fixnum)))
  (exec-sequential-step!
    (lambda (self in-tok step-seed)
      ((closure-stratum-wave-actuator-seq-step-fn self) in-tok step-seed)))
  (exec-parallel-wave!
    (lambda (self seed-tok hole-state hole-ids batch-n)
      (:- ((closure-stratum-wave-actuator-par-wave-fn self)
           seed-tok hole-state hole-ids batch-n)
          :vector)))
  (reconcile-canonical-span!
    (lambda (self toks-s32 n-toks run-final-lmhead?)
      (:- ((closure-stratum-wave-actuator-reconcile-fn self)
           toks-s32 n-toks run-final-lmhead?)
          :vector))))

(def (make-closure-stratum-wave-actuator-iface (recurrent? : :boolean)
                                               (max-holes : :fixnum)
                                               (seq-step-fn : :procedure)
                                               (par-wave-fn : :procedure)
                                               (reconcile-fn : :procedure))
  (StratumWaveActuatorIface
    (make-closure-stratum-wave-actuator
      recurrent? max-holes seq-step-fn par-wave-fn reconcile-fn)))

;; ============================================================================
;; 2. Task & Execution Receipt Records
;; ============================================================================

(defstruct mcone-stratum-hole-task
  ((id                  : :fixnum)
   (max-steps           : :fixnum)
   (prefix-toks         : :list)    ;; optional per-hole syntactic starter tokens
   (skeleton-after-toks : :list))   ;; deterministic token IDs emitted after this hole
  transparent: #t
  final: #t)

(defstruct mcone-stratum-run-receipt
  ((status                 : :symbol)   ;; 'ok | 'dag-rejected | 'barrier-rejected | 'reconcile-failed | 'wave-failed
   (policy-mode            : :symbol)
   (certified?             : :boolean)
   (strata-executed        : :fixnum)
   (parallel-strata-ran    : :fixnum)
   (reconciles-executed    : :fixnum)
   (gdn-reconcile-pending? : :boolean)
   (total-waves            : :fixnum)
   (max-parallel-holes     : :fixnum)
   (per-hole-tokens        : :vector)   ;; vector of lists of generated token IDs per hole
   (canonical-tokens       : :list)     ;; flattened canonical topological token sequence
   (next-seed-tok          : :fixnum)
   (wall-ms                : :flonum))
  transparent: #t
  final: #t)

;; ============================================================================
;; 3. Platform-Agnostic Stratified DAG Executor
;; ============================================================================

(def (%tok-in-eos? (tok : :fixnum) (eos-ids : :list)) => :boolean
  (if (fx< tok 0)
    #t
    (let lp ((xs eos-ids))
      (cond
        ((null? xs) #f)
        ((fx= (:- (car xs) :fixnum) tok) #t)
        (else (lp (cdr xs)))))))

(def (%list->s32 (xs : :list)) => :s32vector
  (let* ((n (length xs))
         (v (make-s32vector n 0)))
    (let lp ((cur xs) (i 0))
      (when (pair? cur)
        (s32vector-set! v i (:- (car cur) :fixnum))
        (lp (cdr cur) (fx+ i 1))))
    v))

(def (%run-seq-hole! (act : StratumWaveActuatorIface)
                     (eos-ids : :list)
                     (seed-tok : :fixnum)
                     (max-steps : :fixnum)
                     (step-seed0 : :fixnum))
  (using (a act :- StratumWaveActuatorIface)
    (let lp ((k 0) (in-tok seed-tok)
             (sd step-seed0) (acc-rev '()) (waves 0))
      (if (fx>= k max-steps)
        (values #t (reverse acc-rev) in-tok waves)
        (let ((res (a.exec-sequential-step! in-tok sd)))
          (if (not (pair? res))
            (values #f (reverse acc-rev) -1 waves)
            (let ((nt (:- (car res) :fixnum))
                  (nf (:- (cdr res) :fixnum)))
              (if (or (fx< nt 0) (not (fx= nf 0)))
                (values #f (reverse acc-rev) -1 waves)
                (if (%tok-in-eos? nt eos-ids)
                  (values #t (reverse (cons nt acc-rev)) nt (fx+ waves 1))
                  (lp (fx+ k 1) nt (fx+ sd 1) (cons nt acc-rev) (fx+ waves 1)))))))))))

(def (%run-parallel-stratum! (act : StratumWaveActuatorIface)
                             (eos-ids : :list)
                             (seed-tok : :fixnum)
                             (hole-ids : :s32vector)
                             (tasks : :vector)
                             (per-hole-toks : :vector))
  (using (a act :- StratumWaveActuatorIface)
    (let* ((width     (s32vector-length hole-ids))
           (hole-st   (make-hash-table))
           (done-vec  (make-vector width #f))
           (acc-vec   (make-vector width '()))
           (max-steps (let lp ((i 0) (ms 0))
                        (if (fx>= i width)
                          ms
                          (let* ((hid (s32vector-ref hole-ids i))
                                 (tk  (:- (vector-ref tasks hid) mcone-stratum-hole-task)))
                            (lp (fx+ i 1) (fxmax ms (mcone-stratum-hole-task-max-steps tk))))))))
      ;; Seed per-hole syntactic starter tokens when provided
      (do ((i 0 (fx+ i 1))) ((fx>= i width))
        (let* ((hid (s32vector-ref hole-ids i))
               (tk  (:- (vector-ref tasks hid) mcone-stratum-hole-task))
               (pfx (mcone-stratum-hole-task-prefix-toks tk)))
          (when (pair? pfx)
            (hash-put! hole-st hid (cons seed-tok pfx)))))
      (let step-lp ((step 0) (waves 0))
        (if (fx>= step max-steps)
          (begin
            (do ((i 0 (fx+ i 1))) ((fx>= i width))
              (let ((hid (s32vector-ref hole-ids i)))
                (vector-set! per-hole-toks hid (reverse (vector-ref acc-vec i)))))
            (values #t waves))
          (let ((act-rev '()))
            (do ((i 0 (fx+ i 1))) ((fx>= i width))
              (let* ((hid (s32vector-ref hole-ids i))
                     (tk  (:- (vector-ref tasks hid) mcone-stratum-hole-task)))
                (when (and (not (vector-ref done-vec i))
                           (fx< step (mcone-stratum-hole-task-max-steps tk)))
                  (set! act-rev (cons i act-rev)))))
            (if (null? act-rev)
              (begin
                (do ((i 0 (fx+ i 1))) ((fx>= i width))
                  (let ((hid (s32vector-ref hole-ids i)))
                    (vector-set! per-hole-toks hid (reverse (vector-ref acc-vec i)))))
                (values #t waves))
              (let* ((act-idx (reverse act-rev))
                     (bn      (length act-idx))
                     (sub-ids (make-s32vector bn 0)))
                (let fill ((xs act-idx) (k 0))
                  (when (pair? xs)
                    (s32vector-set! sub-ids k (s32vector-ref hole-ids (:- (car xs) :fixnum)))
                    (fill (cdr xs) (fx+ k 1))))
                (let* ((wout (a.exec-parallel-wave! seed-tok hole-st sub-ids bn))
                       (rvec (:- (vector-ref wout 0) :vector))
                       (ok?  #t))
                  (let collect ((xs act-idx) (k 0))
                    (when (pair? xs)
                      (let* ((slot (:- (car xs) :fixnum))
                             (ent  (:- (vector-ref rvec k) :vector))
                             (nt   (:- (vector-ref ent 1) :fixnum)))
                        (if (fx< nt 0)
                          (set! ok? #f)
                          (begin
                            (vector-set! acc-vec slot (cons nt (vector-ref acc-vec slot)))
                            (when (%tok-in-eos? nt eos-ids)
                              (vector-set! done-vec slot #t)))))
                      (collect (cdr xs) (fx+ k 1))))
                  (if (not ok?)
                    (values #f (fx+ waves 1))
                    (step-lp (fx+ step 1) (fx+ waves 1))))))))))))

;; Clamps any caller policy cleanly to the actuator's reported capabilities.
(def (%bind-policy-to-actuator (act : StratumWaveActuatorIface)
                               (policy : mcone-execution-policy))
  => mcone-execution-policy
  (using ((a act :- StratumWaveActuatorIface)
          (p policy :- mcone-execution-policy))
    (let* ((rec?   (a.has-recurrent-state?))
           (hw-cap (fxmax 1 (a.max-parallel-holes))))
      (if (not p.spec-parallelizable?)
        (make-strict-sequential-policy rec?)
        (make-spec-parallelizable-policy rec? (fxmin p.max-parallel-holes hw-cap))))))

;; Executes a certified multi-stratum Structural-DAG over any `StratumWaveActuatorIface`.
(def (exec-stratified-mcone-dag! actuator
                                 (eos-ids : :list)
                                 (initial-seed-tok : :fixnum)
                                 (tasks : :vector)
                                 (dep-edges : :list)
                                 (policy : mcone-execution-policy := (make-strict-sequential-policy #t)))
  => mcone-stratum-run-receipt
  (let* ((t0       (time->seconds (current-time)))
         (act      (:- actuator StratumWaveActuatorIface))
         (raw-pol  (%bind-policy-to-actuator act policy))
         (req-cap  (mcone-policy-effective-cap raw-pol))
         (gov-cap  (exec-residency-live-mcone-stratum-width req-cap))
         (n-holes  (vector-length tasks))
         (per-hole (make-vector n-holes '())))
    (if (fx<= gov-cap 0)
      (make-mcone-stratum-run-receipt
        'residency-breaker-open (mcone-execution-policy-mode raw-pol) #f
        0 0 0 #f 0 0 per-hole '() initial-seed-tok
        (* (- (time->seconds (current-time)) t0) 1000.0))
      (let* ((eff-pol  (if (and (mcone-execution-policy-spec-parallelizable? raw-pol)
                                (fx< gov-cap req-cap))
                         (if (fx<= gov-cap 1)
                           (make-strict-sequential-policy
                             (mcone-execution-policy-has-recurrent? raw-pol))
                           (make-spec-parallelizable-policy
                             (mcone-execution-policy-has-recurrent? raw-pol)
                             gov-cap))
                         raw-pol))
             (plan     (compile-mcone-stratum-plan n-holes dep-edges eff-pol))
             (cert     (mcone-stratum-plan-certificate plan))
             (cert-ok? (eq? (mcone-stratum-certificate-reason cert) 'certified)))
        (if (not cert-ok?)
          (make-mcone-stratum-run-receipt
            'dag-rejected (mcone-execution-policy-mode eff-pol) #f
            0 0 0 #f 0 0 per-hole '() initial-seed-tok
            (* (- (time->seconds (current-time)) t0) 1000.0))
          (using (a act :- StratumWaveActuatorIface)
        (let* ((st      (create-mcone-stratum-exec-state plan))
               (strata  (mcone-stratum-plan-strata plan))
               (n-str   (vector-length strata))
               (cur-sd  initial-seed-tok)
               (step-sd 1)
               (waves   0)
               (max-par 0)
               (ran-str 0)
               (canon-rev '())
               (status  'ok))
          (let str-lp ((si 0))
            (when (and (fx< si n-str) (eq? status 'ok))
              (let* ((layer (:- (vector-ref strata si) mcone-stratum-layer))
                     (hids  (mcone-stratum-layer-hole-ids layer))
                     (width (s32vector-length hids)))
                (let-values (((adm? _why) (mcone-stratum-begin-layer! st layer)))
                  (if (not adm?)
                    (set! status 'barrier-rejected)
                    (begin
                      (set! max-par (fxmax max-par width))
                      (if (mcone-stratum-layer-parallel-admitted? layer)
                        ;; Coalesced parallel stratum execution
                        (let-values (((pok? pw)
                                      (%run-parallel-stratum!
                                        act eos-ids cur-sd hids tasks per-hole)))
                          (set! waves (fx+ waves pw))
                          (if (not pok?)
                            (set! status 'wave-failed)
                            (begin
                              (mcone-stratum-complete-layer! st layer)
                              (set! ran-str (fx+ ran-str 1))
                              (let ((str-toks-rev (list cur-sd)))
                                (do ((i 0 (fx+ i 1))) ((fx>= i width))
                                  (let* ((hid  (s32vector-ref hids i))
                                         (tk   (:- (vector-ref tasks hid) mcone-stratum-hole-task))
                                         (pfxs (mcone-stratum-hole-task-prefix-toks tk))
                                         (htks (vector-ref per-hole hid))
                                         (skls (mcone-stratum-hole-task-skeleton-after-toks tk)))
                                    (for-each (lambda (x) (set! str-toks-rev (cons x str-toks-rev))) pfxs)
                                    (for-each (lambda (x) (set! str-toks-rev (cons x str-toks-rev))) htks)
                                    (for-each (lambda (x) (set! str-toks-rev (cons x str-toks-rev))) skls)))
                                (let ((str-toks (reverse str-toks-rev)))
                                  (for-each (lambda (x) (set! canon-rev (cons x canon-rev)))
                                            (cdr str-toks))
                                  (when (mcone-stratum-exec-state-gdn-reconcile-pending? st)
                                    (let* ((rec-s32 (%list->s32 str-toks))
                                           (rn      (s32vector-length rec-s32))
                                           (rres    (a.reconcile-canonical-span! rec-s32 rn #t))
                                           (rok?    (and (vector-ref rres 0) #t))
                                           (next-sd (:- (vector-ref rres 1) :fixnum))
                                           (rchunks (:- (vector-ref rres 2) :fixnum)))
                                      (set! waves (fx+ waves rchunks))
                                      (if (or (not rok?) (fx< next-sd 0))
                                        (set! status 'reconcile-failed)
                                        (begin
                                          (set! cur-sd next-sd)
                                          (mcone-stratum-record-reconcile! st))))))))))
                        ;; Strict sequential single-hole stratum execution
                        (let* ((hid (s32vector-ref hids 0))
                               (tk  (:- (vector-ref tasks hid) mcone-stratum-hole-task))
                               (skl (mcone-stratum-hole-task-skeleton-after-toks tk)))
                          (let-values (((sok? gtoks next-sd sw)
                                        (%run-seq-hole!
                                          act eos-ids cur-sd
                                          (mcone-stratum-hole-task-max-steps tk) step-sd)))
                            (set! waves (fx+ waves sw))
                            (set! step-sd (fx+ step-sd (fxmax 1 sw)))
                            (if (not sok?)
                              (set! status 'wave-failed)
                              (begin
                                (vector-set! per-hole hid gtoks)
                                (for-each (lambda (x) (set! canon-rev (cons x canon-rev))) gtoks)
                                (set! cur-sd next-sd)
                                (when (and (pair? skl) (not (mcone-stratum-layer-is-terminal? layer)))
                                  (let* ((sync-list (cons cur-sd skl))
                                         (sync-s32  (%list->s32 sync-list))
                                         (rres      (a.reconcile-canonical-span!
                                                      sync-s32 (s32vector-length sync-s32) #t))
                                         (rok?      (and (vector-ref rres 0) #t))
                                         (nsd       (:- (vector-ref rres 1) :fixnum))
                                         (rc        (:- (vector-ref rres 2) :fixnum)))
                                    (for-each (lambda (x) (set! canon-rev (cons x canon-rev))) skl)
                                    (set! waves (fx+ waves rc))
                                    (if (or (not rok?) (fx< nsd 0))
                                      (set! status 'reconcile-failed)
                                      (set! cur-sd nsd))))
                                (when (eq? status 'ok)
                                  (mcone-stratum-complete-layer! st layer)
                                  (set! ran-str (fx+ ran-str 1))))))))))
                (str-lp (fx+ si 1)))))
          (make-mcone-stratum-run-receipt
            status
            (mcone-execution-policy-mode eff-pol)
            #t
            ran-str
            (mcone-stratum-exec-state-parallel-strata-completed st)
            (mcone-stratum-exec-state-reconciles-completed st)
            (mcone-stratum-exec-state-gdn-reconcile-pending? st)
            waves
            max-par
            per-hole
            (reverse canon-rev)
            cur-sd
            (* (- (time->seconds (current-time)) t0) 1000.0))))))))))
