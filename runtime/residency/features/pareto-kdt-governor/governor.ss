;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; stage (architectural contract): native actor Trinity `Governor-Actor` Online Auto-Pareto
;;; KDT Calibration & Persistent Profile Cache (`runtime/residency/features/pareto-kdt-governor/governor.ss`).
;;;
;;; Unifies SRFI-226 (`'kdt-pareto-calibrated` algebraic effect) x SRFI-230
;;; (`:std/sync/atomic` packed `(custody:1 | segs:7 | gen:24)` lock-free CAS)
;;; x Gerbil `:std/actor` (`proto:/kontinuum-pareto-kdt-governor`).
;;;
;;; Formal grounding:
;;;   - Lean 4: `dev/proofs/lean/OnlineParetoKdtCalibrationSafety.lean` (5/5 theorems)
;;;   - Quint Apalache: `dev/proofs/quint/online-pareto-kdt-calibration/` (NoError + 5 mutants)
;;;
;;; Typed AOT hot-path module (consumes POO-lowered snapshots): ZERO `Any`/`:t`, ZERO `(thread-sleep!`.

(import :std/interface
        :gerbil/runtime/thread
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-take! atomic-box-replace!)
        :std/sync/completion
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/contracts/wave-observer-capability
                 make-wave-observer-capability
                 register-wave-observer-capability!
                 unregister-wave-observer-capability!
                 invoke-wave-observer-cap!)
        :std/sync/threads
        :std/actor
        :tao3k/kontinuum/runtime/continuation/control-sync-governor
        :tao3k/kontinuum/std/lease/slice-residency-governor
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        "./types.ss")

(export +KDT-MAX-SRAM-BYTES+
        +KDT-MAX-GEN+
        kdt-pack-gen-word kdt-word-custody kdt-word-segs kdt-word-gen
        kdt-segment create-kdt-segment
        kdt-segment-slot-id kdt-segment-sram-bytes kdt-segment-is-0ulp?
        kdt-segment-active-us kdt-segment-baseline-us
        pareto-kdt-table create-pareto-kdt-table
        pareto-kdt-table-gen-word
        pareto-kdt-table-active-segment
        pareto-kdt-admit-candidate!
        pareto-kdt-switch-custody!
        pareto-kdt-save-profile!
        pareto-kdt-load-profile!
        proto:/kontinuum-pareto-kdt-governor
        start-pareto-kdt-governor!
        stop-pareto-kdt-governor!
        governor-calibrate-segment!
        governor-run-pareto-sweep!
        governor-switch-custody!
        governor-snapshot
        pareto-kdt-governor-telemetry
        install-pareto-kdt-governor!
        pareto-kdt-observe-wave!
        register-wave-observer!
        pareto-kdt-couple-self-evolution!
        shutdown-pareto-kdt-governor!
        (struct-out runtime-pareto-kdt-governor-adapter)
        make-pareto-kdt-governor-iface
        pareto-kdt-governor-fault-count
        reset-pareto-kdt-governor-fault-count!)

(def *pareto-kdt-governor-fault-count* (make-atomic-fxbox 0))
(def (pareto-kdt-governor-fault-count) => :fixnum (atomic-fxbox-ref *pareto-kdt-governor-fault-count* (memory-order acquire)))
(def (reset-pareto-kdt-governor-fault-count!) (atomic-fxbox-set! *pareto-kdt-governor-fault-count* 0 (memory-order release)) (void))
(def (%pareto-kdt-governor-record-fault! _e) (atomic-fxbox-fetch-add! *pareto-kdt-governor-fault-count* 1 (memory-order relaxed)) (void))

(def +KDT-MAX-SRAM-BYTES+ 32768)
(def +KDT-MAX-GEN+ #xFFFFFF)

;; SRFI-230 Packed Atomic KDT Generation Word (`custody:1 | segs:7 | gen:24`, Lean Thm 4 bijection)
(def (kdt-pack-gen-word (custody : :fixnum) (segs : :fixnum) (gen : :fixnum)) => :fixnum
  (fxior (fxand custody 1)
         (fxarithmetic-shift-left (fxand segs 127) 1)
         (fxarithmetic-shift-left (fxand gen +KDT-MAX-GEN+) 8)))

(def (kdt-word-custody (w : :fixnum)) => :fixnum (fxand w 1))
(def (kdt-word-segs    (w : :fixnum)) => :fixnum (fxand (fxarithmetic-shift-right w 1) 127))
(def (kdt-word-gen     (w : :fixnum)) => :fixnum (fxarithmetic-shift-right w 8))

(def *pkdt-accepted*    (make-atomic-fxbox 0))
(def *pkdt-rejected*    (make-atomic-fxbox 0))
(def *pkdt-cas-flips*   (make-atomic-fxbox 0))
(def *pkdt-sweeps*           (make-atomic-fxbox 0))
(def *pkdt-profile-io*       (make-atomic-fxbox 0))
(def *pkdt-pressure-denials* (make-atomic-fxbox 0))

(defstruct kdt-segment
  ((slot-id     : :fixnum)
   (sram-bytes  : :fixnum)
   (is-0ulp?    : :boolean)
   (active-us   : :fixnum)
   (baseline-us : :fixnum))
  final: #t)

(def (create-kdt-segment (slot-id : :fixnum) (sram-bytes : :fixnum)
                         (is-0ulp? : :boolean) (us : :fixnum)) => kdt-segment
  (make-kdt-segment slot-id sram-bytes is-0ulp? us us))

(defstruct pareto-kdt-table
  ((backend     : :string)
   (segments    : :vector)   ;; vector[N] of kdt-segment
   (mu          : AtomicBox)    ;; serializes admit/switch-custody writes (0 TOCTOU)
   gen-word-box              ;; SRFI-230 atomic-fxbox: (custody:1 | segs:7 | gen:24)
   governor-peer)            ;; Peer | #f
  final: #t)

(defrules %with-kdt-lock ()
  ((_ tbl body ...)
   (with-completion-fifo-gate (pareto-kdt-table-mu tbl) body ...)))

(def (create-pareto-kdt-table (backend : :string) (init-segments : :vector)
                              (require-audit? : :boolean := #t)) => pareto-kdt-table
  (let ((n (vector-length init-segments)))
    (when (fx> n 127)
      (error "create-pareto-kdt-table: segment count exceeds 7-bit packed word limit (127)" n))
    (let ((v (make-vector n)))
      (let lp ((i 0))
        (when (fx< i n)
          (vector-set! v i (vector-ref init-segments i))
          (lp (fx+ i 1))))
      (make-pareto-kdt-table
        backend v
        (make-completion-fifo-gate 'kont-pareto-kdt-table)
        (make-atomic-fxbox (kdt-pack-gen-word (if require-audit? 1 0) n 1))
        #f))))

(def (pareto-kdt-table-gen-word (tbl : pareto-kdt-table)) => :fixnum
  (atomic-fxbox-ref (pareto-kdt-table-gen-word-box tbl) (memory-order acquire)))

(def (pareto-kdt-table-active-segment (tbl : pareto-kdt-table) (bucket : :fixnum)) => kdt-segment
  (:- (vector-ref (pareto-kdt-table-segments tbl) bucket) kdt-segment))

(def (%cas-advance-gen! box (new-custody : :fixnum)) => :fixnum
  (let lp ()
    (let* ((w   (atomic-fxbox-ref box (memory-order acquire)))
           (seg (kdt-word-segs w))
           (g0  (kdt-word-gen w)))
      (if (fx>= g0 +KDT-MAX-GEN+)
        -1
        (let* ((gen (fx+ g0 1))
               (nw  (kdt-pack-gen-word new-custody seg gen)))
          (if (fx= (atomic-fxbox-compare-and-swap! box w nw (memory-order acquire-release)) w)
            (begin
              (atomic-fxbox-fetch-add! *pkdt-cas-flips* 1 (memory-order relaxed))
              nw)
            (lp)))))))

;; Strictly enforces Lean 4 Theorems 1, 2, 3, and 5 fail-closed, serialized under
;; `tbl.mu` to eliminate admit-vs-switch-custody and concurrent-admit TOCTOU races!
(def (pareto-kdt-admit-candidate! (tbl : pareto-kdt-table) (bucket : :fixnum)
                                  (slot-id : :fixnum) (sram-bytes : :fixnum)
                                  (is-0ulp? : :boolean) (cand-us : :fixnum)) => :boolean
  (let* ((segs (pareto-kdt-table-segments tbl))
         (n    (vector-length segs)))
    (if (or (fx< bucket 0) (fx>= bucket n))
      (begin
        (atomic-fxbox-fetch-add! *pkdt-rejected* 1 (memory-order relaxed))
        #f)
      (:- (let-values (((srg-adm? srg-lvl srg-madm?) (slice-residency-state)))
            (let ((sram-cap (slice-residency-kdt-sram-ceiling
                              +KDT-MAX-SRAM-BYTES+ srg-adm? srg-lvl srg-madm?)))
              (if (fx<= sram-cap 0)
                (begin
                  (atomic-fxbox-fetch-add! *pkdt-pressure-denials* 1 (memory-order relaxed))
                  (atomic-fxbox-fetch-add! *pkdt-rejected* 1 (memory-order relaxed))
                  (.call (default-slice-residency-governor) record-kdt-sweep-deny!)
                  #f)
                (let-values (((admitted? new-gen)
                              (%with-kdt-lock tbl
                                (let* ((box (pareto-kdt-table-gen-word-box tbl))
                                       (w   (atomic-fxbox-ref box (memory-order acquire)))
                                       (req-audit? (fx= (kdt-word-custody w) 1))
                                       (cur (:- (vector-ref segs bucket) kdt-segment))
                                       (custody-ok? (or (not req-audit?) is-0ulp?))
                                       (sram-ok?    (and (fx> sram-bytes 0) (fx<= sram-bytes sram-cap)))
                                       (faster?     (and (fx> cand-us 0) (fx< cand-us (kdt-segment-active-us cur))))
                                       (gen-ok?     (fx< (kdt-word-gen w) +KDT-MAX-GEN+)))
                                  (if (and custody-ok? sram-ok? faster? gen-ok?)
                                    (let ((next-seg (make-kdt-segment slot-id sram-bytes is-0ulp? cand-us
                                                                      (kdt-segment-baseline-us cur))))
                                      (vector-set! segs bucket next-seg)
                                      (let ((nw (%cas-advance-gen! box (if req-audit? 1 0))))
                                        (if (fx>= nw 0)
                                          (begin
                                            (atomic-fxbox-fetch-add! *pkdt-accepted* 1 (memory-order relaxed))
                                            (values #t (kdt-word-gen nw)))
                                          (begin
                                            (vector-set! segs bucket cur)
                                            (atomic-fxbox-fetch-add! *pkdt-rejected* 1 (memory-order relaxed))
                                            (values #f 0)))))
                                    (begin
                                      (atomic-fxbox-fetch-add! *pkdt-rejected* 1 (memory-order relaxed))
                                      (values #f 0)))))))
                  (when admitted?
                    (try-perform! 'kdt-pareto-calibrated
                                  (vector bucket slot-id cand-us new-gen)
                                  (lambda () #f)))
                  admitted?))))
          :boolean))))

(def (pareto-kdt-switch-custody! (tbl : pareto-kdt-table) (require-audit? : :boolean)) => :boolean
  (%with-kdt-lock tbl
    (let* ((segs (pareto-kdt-table-segments tbl))
           (n    (vector-length segs))
           ;; Upgrading back to Audit0ULP is allowed ONLY if all active segments are 0-ULP!
           (all-0ulp?
            (let lp ((i 0))
              (cond
               ((fx>= i n) #t)
               ((not (kdt-segment-is-0ulp? (:- (vector-ref segs i) kdt-segment))) #f)
               (else (lp (fx+ i 1)))))))
      (if (and require-audit? (not all-0ulp?))
        #f
        (fx>= (%cas-advance-gen! (pareto-kdt-table-gen-word-box tbl) (if require-audit? 1 0)) 0)))))

(def %pkdt-atomic-seq-box (make-atomic-fxbox 0))

(def (%pkdt-write-atomic-form! (path : :string) form) => :void
  (write-atomic-sexp! path "pkdt" %pkdt-atomic-seq-box form))

;; Persistent S-expression Pareto KDT profile cache (tear-free locked snapshot + atomic temp rename)
(def (pareto-kdt-save-profile! (tbl : pareto-kdt-table) (path : :string)) => :boolean
  (if (fx= (string-length path) 0)
    #f
    (let-values (((w entries)
                  (%with-kdt-lock tbl
                    (let* ((segs (pareto-kdt-table-segments tbl))
                           (n    (vector-length segs))
                           (w0   (pareto-kdt-table-gen-word tbl))
                           (es
                            (let lp ((i 0) (acc '()))
                              (if (fx>= i n)
                                (reverse acc)
                                (let ((s (:- (vector-ref segs i) kdt-segment)))
                                  (lp (fx+ i 1)
                                      (cons (list i (kdt-segment-slot-id s) (kdt-segment-sram-bytes s)
                                                  (kdt-segment-is-0ulp? s) (kdt-segment-active-us s))
                                            acc)))))))
                      (values w0 es)))))
      (%pkdt-write-atomic-form!
        path
        (list 'kont-pareto-kdt-v1 (pareto-kdt-table-backend tbl)
              (kdt-word-custody w) (kdt-word-gen w) entries))
      (atomic-fxbox-fetch-add! *pkdt-profile-io* 1 (memory-order relaxed))
      #t)))

(def (pareto-kdt-load-profile! (tbl : pareto-kdt-table) (path : :string)) => :fixnum
  (let* ((form (read-bounded-regular-sexp path))
         (applied 0))
    (when (and (list? form) (fx>= (length form) 5)
               (eq? (car form) 'kont-pareto-kdt-v1)
               (string? (list-ref form 1))
               (string=? (list-ref form 1) (pareto-kdt-table-backend tbl)))
      (let ((entries (list-ref form 4)))
        (when (list? entries)
          (for-each
            (lambda (e)
              (when (and (list? e) (fx>= (length e) 5)
                         (fixnum? (list-ref e 0)) (fixnum? (list-ref e 1))
                         (fixnum? (list-ref e 2)) (boolean? (list-ref e 3))
                         (fixnum? (list-ref e 4))
                         (pareto-kdt-admit-candidate!
                           tbl (:- (list-ref e 0) :fixnum) (:- (list-ref e 1) :fixnum)
                           (:- (list-ref e 2) :fixnum) (:- (list-ref e 3) :boolean)
                           (:- (list-ref e 4) :fixnum)))
                (set! applied (fx+ applied 1))))
            entries))))
    (atomic-fxbox-fetch-add! *pkdt-profile-io* 1 (memory-order relaxed))
    applied))

;;; ── Supervised Gerbil `:std/actor` Governor-Actor ────────────────────────

(def proto:/kontinuum-pareto-kdt-governor "/tao3k/kontinuum/pareto-kdt-governor/v1")

(def (start-pareto-kdt-governor! (tbl : pareto-kdt-table)) => pareto-kdt-table
  (let* ((ready (make-completion 'pareto-kdt-governor-ready))
         (th
          (spawn-actor
            (lambda ()
              (actor-local-state)
              (completion-try-post! ready #t)
              (let lp ()
                (<- protocol: proto:/kontinuum-pareto-kdt-governor
                    (['calibrate-segment b slot sram is0ulp us]
                     (--> (pareto-kdt-admit-candidate! tbl (:- b :fixnum) (:- slot :fixnum)
                                                       (:- sram :fixnum) (:- is0ulp :boolean)
                                                       (:- us :fixnum)))
                     (lp))
                    (['calibrate-sweep candidates]
                     (let-values (((adm? plvl madm?) (slice-residency-state)))
                       (if (not (slice-residency-kdt-sweep-admissible? adm? plvl madm?))
                         (begin
                           (atomic-fxbox-fetch-add! *pkdt-pressure-denials* 1 (memory-order relaxed))
                           (.call (default-slice-residency-governor) record-kdt-sweep-deny!)
                           (--> 0))
                         (begin
                           (atomic-fxbox-fetch-add! *pkdt-sweeps* 1 (memory-order relaxed))
                           (let ((admitted 0))
                             (for-each
                               (lambda (c)
                                 (when (pareto-kdt-admit-candidate!
                                         tbl (:- (list-ref c 0) :fixnum) (:- (list-ref c 1) :fixnum)
                                         (:- (list-ref c 2) :fixnum) (:- (list-ref c 3) :boolean)
                                         (:- (list-ref c 4) :fixnum))
                                   (set! admitted (fx+ admitted 1))))
                               candidates)
                             (--> admitted)))))
                     (lp))
                    (['switch-custody req-audit?]
                     (--> (pareto-kdt-switch-custody! tbl (:- req-audit? :boolean)))
                     (lp))
                    (['snapshot]
                     (let-values (((w out)
                                   (%with-kdt-lock tbl
                                     (let* ((w0   (pareto-kdt-table-gen-word tbl))
                                            (segs (pareto-kdt-table-segments tbl))
                                            (n    (vector-length segs))
                                            (v    (make-vector n)))
                                       (let cp ((i 0))
                                         (when (fx< i n)
                                           (let ((s (:- (vector-ref segs i) kdt-segment)))
                                             (vector-set! v i (vector (kdt-segment-slot-id s)
                                                                      (kdt-segment-sram-bytes s)
                                                                      (kdt-segment-is-0ulp? s)
                                                                      (kdt-segment-active-us s))))
                                           (cp (fx+ i 1))))
                                       (values w0 v)))))
                       (--> (vector (kdt-word-custody w) (kdt-word-gen w) out)))
                     (lp))
                    ('stop
                     (--> 'stopped)))))
            '()
            'kont-pareto-kdt-governor
            #f)))
    (completion-wait! ready)
    (set! (pareto-kdt-table-governor-peer tbl) (LocalActor th))
    tbl))

(def (stop-pareto-kdt-governor! (tbl : pareto-kdt-table)) => :symbol
  (let ((peer (pareto-kdt-table-governor-peer tbl)))
    (set! (pareto-kdt-table-governor-peer tbl) #f)
    (if peer
      (with-catch (lambda (_) (%pareto-kdt-governor-record-fault! #f) 'stopped)
        (lambda () (actor-call (:- peer Peer) 'stop proto:/kontinuum-pareto-kdt-governor timeout: 5.0)))
      'stopped)))

(def (governor-calibrate-segment! (tbl : pareto-kdt-table) (b : :fixnum) (slot : :fixnum)
                                  (sram : :fixnum) (is0ulp : :boolean) (us : :fixnum))
  (actor-call (:- (pareto-kdt-table-governor-peer tbl) Peer)
              ['calibrate-segment b slot sram is0ulp us]
              proto:/kontinuum-pareto-kdt-governor timeout: 5.0))

(def (governor-run-pareto-sweep! (tbl : pareto-kdt-table) (candidates : :list))
  (actor-call (:- (pareto-kdt-table-governor-peer tbl) Peer)
              ['calibrate-sweep candidates]
              proto:/kontinuum-pareto-kdt-governor timeout: 10.0))

(def (governor-switch-custody! (tbl : pareto-kdt-table) (req-audit? : :boolean))
  (actor-call (:- (pareto-kdt-table-governor-peer tbl) Peer)
              ['switch-custody req-audit?]
              proto:/kontinuum-pareto-kdt-governor timeout: 5.0))

(def (governor-snapshot (tbl : pareto-kdt-table))
  (actor-call (:- (pareto-kdt-table-governor-peer tbl) Peer)
              ['snapshot]
              proto:/kontinuum-pareto-kdt-governor timeout: 5.0))

;; Lock-free SRFI-230 atomic box eliminates bare-mutable `*live-kdt-governor*` race.
(def *kdt-governor-box* (make-atomic-box #f))
(def *pkdt-observed-waves* (make-atomic-fxbox 0))

;; Register an optional zero-overhead fast-wave observer (e.g. `CadenceOrchestratorProto.`)
;; via Tier-1 `:clan/poo/mop` `WaveObserverCap.`, invoked alongside every live
;; `scheduler-core.ss` wave observation.
(def (register-wave-observer! fn) => :void
  (cond ((not fn) (unregister-wave-observer-capability!))
        ((procedure? fn)
         (register-wave-observer-capability!
           (make-wave-observer-capability 'wave-observer fn)))
        (else (error "register-live-wave-observer!: expected procedure or #f" fn)))
  (void))

;; Couple live Pareto-KDT kernel custody with architectural contract self-evolution 0-ULP state.
(def (pareto-kdt-couple-self-evolution! (require-0ulp? : :boolean))
  (let ((tbl (atomic-box-ref *kdt-governor-box* (memory-order acquire))))
    (if (pareto-kdt-table? tbl)
      (governor-switch-custody! tbl require-0ulp?)
      #f)))

;; Install live Governor-Actor on server startup.
;; Stock baseline segments (143..146) are 0-ULP deterministic kernels (`is-0ulp? = #t`),
;; while `audit-0ulp?` selects initial custody (`1 = Audit0ULP`, `0 = FastCommodity`).
(def (install-pareto-kdt-governor! (backend : :string) (audit-0ulp? : :boolean))
  (let ((prev (atomic-box-take! *kdt-governor-box*)))
    (when (pareto-kdt-table? prev)
      (stop-pareto-kdt-governor! prev)))
  (let* ((segs (vector (create-kdt-segment 143 12288 #t 1570)
                       (create-kdt-segment 144 16384 #t 2950)
                       (create-kdt-segment 145 16384 #t 1610)
                       (create-kdt-segment 146 16384 #t 3020)))
         (tbl  (start-pareto-kdt-governor!
                 (create-pareto-kdt-table backend segs audit-0ulp?))))
    (atomic-box-replace! *kdt-governor-box* tbl
      (lambda (prev)
        (when (pareto-kdt-table? prev)
          (stop-pareto-kdt-governor! prev))))
    tbl))

;; Lock-free hot-path wave observation for active Governor-Actor (`scheduler-core.ss`).
(def (pareto-kdt-observe-wave! (batch-size : :fixnum) (wave-us : :fixnum)) => :fixnum
  (invoke-wave-observer-cap! batch-size wave-us)
  (let ((tbl (atomic-box-ref *kdt-governor-box* (memory-order acquire))))
    (if (and (pareto-kdt-table? tbl) (fx> batch-size 0) (fx>= wave-us 0))
      (begin
        (atomic-fxbox-fetch-add! *pkdt-observed-waves* 1 (memory-order relaxed))
        (let* ((seg-idx (cond ((fx<= batch-size 1) 0)
                              ((fx<= batch-size 16) 1)
                              ((fx<= batch-size 32) 2)
                              (else 3)))
               (seg (pareto-kdt-table-active-segment tbl seg-idx)))
          (kdt-segment-slot-id seg)))
      0)))

(def (shutdown-pareto-kdt-governor!) => :symbol
  (let ((tbl (atomic-box-swap! *kdt-governor-box* #f (memory-order acquire-release))))
    (if (pareto-kdt-table? tbl)
      (stop-pareto-kdt-governor! tbl)
      'stopped)))

(def (pareto-kdt-governor-telemetry)
  (let ((tbl (atomic-box-ref *kdt-governor-box* (memory-order acquire))))
    (hash ("live_wired"            (pareto-kdt-table? tbl))
          ("live_waves_observed"   (atomic-fxbox-ref *pkdt-observed-waves* (memory-order acquire)))
          ("active_generation"     (if (pareto-kdt-table? tbl)
                                     (kdt-word-gen (pareto-kdt-table-gen-word tbl))
                                     0))
          ("calibrations_accepted" (atomic-fxbox-ref *pkdt-accepted* (memory-order acquire)))
          ("calibrations_rejected" (atomic-fxbox-ref *pkdt-rejected* (memory-order acquire)))
          ("pressure_denials"      (atomic-fxbox-ref *pkdt-pressure-denials* (memory-order acquire)))
          ("cas_generation_flips"  (atomic-fxbox-ref *pkdt-cas-flips* (memory-order acquire)))
          ("pareto_sweeps"         (atomic-fxbox-ref *pkdt-sweeps* (memory-order acquire)))
          ("profile_io_ops"        (atomic-fxbox-ref *pkdt-profile-io* (memory-order acquire))))))

(defstruct runtime-pareto-kdt-governor-adapter () final: #t)

(defmethod {pack-gen-word runtime-pareto-kdt-governor-adapter}
  (lambda (_self custody segs gen) (kdt-pack-gen-word custody segs gen)))
(defmethod {word-custody runtime-pareto-kdt-governor-adapter}
  (lambda (_self w) (kdt-word-custody w)))
(defmethod {word-segs runtime-pareto-kdt-governor-adapter}
  (lambda (_self w) (kdt-word-segs w)))
(defmethod {word-gen runtime-pareto-kdt-governor-adapter}
  (lambda (_self w) (kdt-word-gen w)))
(defmethod {create-segment runtime-pareto-kdt-governor-adapter}
  (lambda (_self slot-id sram-bytes zero-ulp-ok? lat-us)
    (create-kdt-segment slot-id sram-bytes zero-ulp-ok? lat-us)))
(defmethod {create-table runtime-pareto-kdt-governor-adapter}
  (lambda (_self backend init-segments require-audit?)
    (create-pareto-kdt-table backend init-segments require-audit?)))
(defmethod {gen-word runtime-pareto-kdt-governor-adapter}
  (lambda (_self tbl) (pareto-kdt-table-gen-word tbl)))
(defmethod {active-segment runtime-pareto-kdt-governor-adapter}
  (lambda (_self tbl bucket) (pareto-kdt-table-active-segment tbl bucket)))
(defmethod {admit-candidate! runtime-pareto-kdt-governor-adapter}
  (lambda (_self tbl bucket slot-id sram-bytes zero-ulp-ok? lat-us)
    (pareto-kdt-admit-candidate! tbl bucket slot-id sram-bytes zero-ulp-ok? lat-us)))
(defmethod {switch-custody! runtime-pareto-kdt-governor-adapter}
  (lambda (_self tbl require-audit?) (pareto-kdt-switch-custody! tbl require-audit?)))
(defmethod {snapshot runtime-pareto-kdt-governor-adapter}
  (lambda (_self tbl) (governor-snapshot tbl)))

(def (make-pareto-kdt-governor-iface)
  (ParetoKdtGovernorIface (make-runtime-pareto-kdt-governor-adapter)))
