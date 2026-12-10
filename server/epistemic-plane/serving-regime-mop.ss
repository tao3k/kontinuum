;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/epistemic-plane/serving-regime-mop
;;; Feature:   Plane-1 Open CLOS-MOP Serving Regimes & Domain Generics +
;;;            Plane-2 Lock-Free Atomic CLOS Epoch Lowering +
;;;            Plane-3 Native `:std/interface` Unboxed Hot Vtables
;;;            (`SpanOracleIface`, `SpanDrafterIface`, `WaveActuatorIface`,
;;;             `SpanEmitterIface`) for the Entropy-Driven Span-First Kernel.
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO `ObjectContract.`.

(import :std/interface
        :std/sync/atomic
        (only-in :std/sync/mutex-guard with-owned-mutex-wait)
        (only-in :clan/poo/object .def .o .mix .@ .call object?)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/lease/objects
        :tao3k/kontinuum/std/algorithms/suffix-automaton
        :tao3k/kontinuum/std/algorithms/ngram-engram
        :tao3k/kontinuum/std/algorithms/latent-micro-propagator
        :tao3k/kontinuum/runtime/emmu-kv/byte-dfa
        :tao3k/kontinuum/runtime/decode/features/epistemic-orchestrator/engine
        "epistemic-execution-backbone.ss")

(export
  ;; 1. Plane-3 Native `:std/interface` Unboxed Hot-Path Vtables
  (interface-out SpanOracleIface)
  (interface-out SpanDrafterIface)
  (interface-out WaveActuatorIface)
  (interface-out SpanEmitterIface)

  ;; Concrete `final: #t` Implementations
  (struct-out noop-span-oracle)
  make-noop-span-oracle-iface
  (struct-out byte-dfa-span-oracle)
  make-byte-dfa-span-oracle-iface
  (struct-out suffix-automaton-span-drafter)
  make-suffix-automaton-span-drafter-iface
  (struct-out closed-set-l2-span-drafter)
  make-closed-set-l2-span-drafter-iface
  (struct-out bypass-span-drafter)
  make-bypass-span-drafter-iface
  (struct-out closure-wave-actuator)
  make-closure-wave-actuator-iface
  (struct-out sync-buffer-span-emitter)
  make-sync-buffer-span-emitter-iface
  sync-buffer-emitter-text
  sync-buffer-emitter-done-count
  sync-buffer-emitter-frame-count

  ;; 2. Typed Request Summary, Turn Span Plan & Wave Admission Records
  (struct-out request-signal-summary)
  (struct-out turn-span-plan)
  (struct-out wave-admission-request)

  ;; 3. Plane-1 Orthogonal POO Serving Regimes (`.mix` inheritance, zero `.cc`)
  CodingEditRegime.
  ToolCallRegime.
  OpenReasoningRegime.
  ColdNoveltyRegime.
  SpanServingEngineBase.
  SpanServingAdmissionPolicyBase.
  DefaultSpanServingEngine.

  ;; 4. Plane-1 Open Domain CLOS-MOP Generics (+ `$clos-generic`)
  classify-serving-regime      classify-serving-regime$clos-generic
  compile-turn-span-plan       compile-turn-span-plan$clos-generic
  admit-serving-wave?          admit-serving-wave?$clos-generic
  select-span-drafter          select-span-drafter$clos-generic
  collect-serving-diagnostics  collect-serving-diagnostics$clos-generic

  ;; 5. Plane-2 Lock-Free Atomic CLOS Epoch Fast Paths & Telemetry
  classify-serving-regime-fast
  admit-serving-wave?-fast
  default-serving-regime-telemetry-sink
  ServingRegimeTelemetryCollector.)

;; ============================================================================
;; 1. Plane-3 Native `:std/interface` Unboxed Hot-Path Vtables
;; ============================================================================

;; Deterministic forced-span (`|O(C)| = 1`) and closed-set (`2 <= |C| <= 16`)
;; oracle interface backed by CSR Byte-DFA or noop bypass.
(interface SpanOracleIface
  (probe-forced-span! cur-tok out-s32 cap) => :fixnum
  (probe-closed-set! cur-tok out-s32 cap) => :fixnum
  (advance-token! tok) => :void
  (reset-oracle!) => :void)

;; Zero-DRAM context/copy and closed-set L2 span drafter interface.
(interface SpanDrafterIface
  (draft-span! ctx-s32 ctx-len out-s32 cap) => :fixnum
  (ingest-token! tok) => :void
  (record-accept! drafted accepted) => :void
  (drafter-kind) => :symbol)

;; Coalesced GPU/oracle wave execution interface: accepts lazy-synced forced
;; tokens + R2 draft tokens and returns `#(accepted next-tok entropy-cb depth-exited? dram-bytes)`.
(interface WaveActuatorIface
  (exec-coalesced-wave! sync-s32 sync-n draft-s32 draft-n mcde-ok?) => :vector)

;; Zero-alloc SSE or sync-buffer span emission interface.
(interface SpanEmitterIface
  (emit-delta! req-id model is-chat? text) => :fixnum
  (emit-tool-delta! req-id model tcalls meta usage) => :fixnum
  (emit-final! req-id model is-chat? reason meta usage) => :fixnum
  (emit-done!) => :fixnum)

;; --- Concrete `final: #t` SpanOracle Implementations ---

(defstruct noop-span-oracle
  ((tag : :symbol))
  final: #t)

(implement SpanOracleIface noop-span-oracle
  (probe-forced-span! (lambda (_self _cur-tok _out-s32 _cap) 0))
  (probe-closed-set!  (lambda (_self _cur-tok _out-s32 _cap) 0))
  (advance-token!     (lambda (_self _tok) (void)))
  (reset-oracle!      (lambda (_self) (void))))

(def (make-noop-span-oracle-iface)
  (SpanOracleIface (make-noop-span-oracle 'noop)))

(defstruct byte-dfa-span-oracle
  ((ops         : dfa-tok-ops)
   dfa
   tok
   (vocab-size  : :fixnum)
   (start-state : :fixnum)
   (cur-state   : :fixnum)
   (eos-id      : :fixnum)
   (meta-buf    : :s32vector))
  final: #t)

(def (%bdfa-probe-forced! (self : byte-dfa-span-oracle) _cur-tok (out-s32 : :s32vector) (cap : :fixnum)) => :fixnum
  (using (o self :- byte-dfa-span-oracle)
    (if (or (not o.dfa) (not o.tok) (fx< o.cur-state 0) (fx<= o.vocab-size 0) (fx<= cap 0))
      0
      (let* ((lim (fxmin cap (s32vector-length out-s32)))
             (jk  (byte-dfa-jump-forward-s32! o.ops o.dfa o.tok o.vocab-size o.cur-state lim out-s32 o.meta-buf))
             (hit-eos? (not (fx= (s32vector-ref o.meta-buf 1) 0)))
             (n-forced (if (and hit-eos? (fx> jk 0)) (fx- jk 1) jk)))
        (let lp ((i 0 :- :fixnum))
          (when (fx< i n-forced)
            (let ((ns (byte-dfa-step-token o.ops o.dfa o.tok o.cur-state (s32vector-ref out-s32 i))))
              (when (fx>= ns 0)
                (set! o.cur-state ns)))
            (lp (fx+ i 1))))
        n-forced))))

(def (%bdfa-probe-closed! (self : byte-dfa-span-oracle) _cur-tok (out-s32 : :s32vector) (cap : :fixnum)) => :fixnum
  (using (o self :- byte-dfa-span-oracle)
    (if (or (not o.dfa) (not o.tok) (fx< o.cur-state 0) (fx<= o.vocab-size 0) (fx<= cap 0))
      0
      (let ((deg (byte-dfa-state-allowed-tokens-s32!
                   o.ops o.dfa o.tok o.vocab-size o.cur-state (fxmin 16 (fxmin cap (s32vector-length out-s32))) out-s32)))
        (if (and (fx>= deg 2) (fx<= deg 16)) deg 0)))))

(def (%bdfa-advance! (self : byte-dfa-span-oracle) (tok-id : :fixnum)) => :void
  (using (o self :- byte-dfa-span-oracle)
    (when (and o.dfa o.tok (fx>= o.cur-state 0) (fx>= tok-id 0)
               (or (fx< o.eos-id 0) (not (fx= tok-id o.eos-id))))
      (let ((ns (byte-dfa-step-token o.ops o.dfa o.tok o.cur-state tok-id)))
        (when (fx>= ns 0)
          (set! o.cur-state ns)))))
  (void))

(def (%bdfa-reset! (self : byte-dfa-span-oracle)) => :void
  (set! (byte-dfa-span-oracle-cur-state self) (byte-dfa-span-oracle-start-state self))
  (void))

(implement SpanOracleIface byte-dfa-span-oracle
  (probe-forced-span! %bdfa-probe-forced!)
  (probe-closed-set!  %bdfa-probe-closed!)
  (advance-token!     %bdfa-advance!)
  (reset-oracle!      %bdfa-reset!))

(def (make-byte-dfa-span-oracle-iface (ops : dfa-tok-ops) dfa tok
                                      (vocab-size : :fixnum)
                                      (start-state : :fixnum := 0)
                                      (eos-id : :fixnum := -1))
  (SpanOracleIface
    (make-byte-dfa-span-oracle ops dfa tok vocab-size start-state start-state eos-id (make-s32vector 2 0))))

;; --- Concrete `final: #t` Confidence-Gated + Zero-Regret Neural SpanDrafter ---
;; Tier-1A Suffix -> Tier-1B Diamond Salvage -> Tier-1C L2 4-Gram Engram -> Tier-2B Neural ROI Gate.
(defstruct suffix-automaton-span-drafter
  (sd (max-gamma : :fixnum) (drafted-b : :t) (accepted-b : :t)
   (hits : :fixnum) (miss-streak : :fixnum)
   (last-draft : :s32vector) (last-dn : :fixnum)
   (salvage-vec : :s32vector) (salvage-len : :fixnum)
   engram-opt (ctx-ring : :s32vector) (ctx-len : :fixnum)
   (eng-toks : :u32vector) (eng-scores : :u16vector)
   neural-fn (neural-mode : :fixnum) (neural-probes : :fixnum)
   (last-neural? : :boolean) (last-neural-us : :fixnum))
  final: #t)

(def (%sad-effective-bounds (hits : :fixnum) (streak : :fixnum) (lim : :fixnum))
  (cond
    ((and (fx= hits 0) (fx>= streak 2)) (values 5 (fxmin lim 4)))
    ((and (fx= hits 0) (fx= streak 1))  (values 4 (fxmin lim 4)))
    ((fx= hits 0)                       (values 3 (fxmin lim 7)))
    ((fx>= streak 2)                    (values 4 (fxmin lim 4)))
    ((fx= streak 1)                     (values 3 (fxmin lim 7)))
    ((fx= hits 1)                       (values 2 (fxmin lim 15)))
    (else                               (values 2 (fxmin lim 31)))))

(def (%sad-try-salvage! (d : suffix-automaton-span-drafter) (out-s32 : :s32vector) (lim : :fixnum)) => :fixnum
  (let ((slen (suffix-automaton-span-drafter-salvage-len d))
        (clen (suffix-automaton-span-drafter-ctx-len d)))
    (if (or (fx< slen 2) (fx<= clen 0) (fx<= lim 0))
      0
      (let* ((svec (suffix-automaton-span-drafter-salvage-vec d))
             (ltok (s32vector-ref (suffix-automaton-span-drafter-ctx-ring d) (fx- clen 1)))
             (scan-lim (fxmin 3 (fx- slen 1))))
        (let lp ((k 0 :- :fixnum))
          => :fixnum
          (cond
            ((fx>= k scan-lim) 0)
            ((fx= (s32vector-ref svec k) ltok)
             (let ((cnt (fxmin (fxmin lim 15) (fx- slen (fx+ k 1)))))
               (do ((i 0 (fx+ i 1))) ((fx>= i cnt))
                 (s32vector-set! out-s32 i (s32vector-ref svec (fx+ k 1 i))))
               (set! (suffix-automaton-span-drafter-salvage-len d) 0)
               cnt))
            (else (lp (fx+ k 1)))))))))

(def (%sad-try-neural! (d : suffix-automaton-span-drafter) (out-s32 : :s32vector) (lim : :fixnum)) => :fixnum
  (let ((nfn (suffix-automaton-span-drafter-neural-fn d))
        (clen (suffix-automaton-span-drafter-ctx-len d)))
    (if (or (not (procedure? nfn)) (fx< (suffix-automaton-span-drafter-neural-mode d) 0)
            (fx<= clen 0) (fx<= lim 0))
      0
      (let* ((ltok (s32vector-ref (suffix-automaton-span-drafter-ctx-ring d) (fx- clen 1)))
             (t0   (time->seconds (current-time)))
             (toks (with-catch (lambda (_e) '()) (lambda () (nfn ltok (fxmin 6 lim)))))
             (dtus (inexact->exact (round (* (- (time->seconds (current-time)) t0) 1000000.0))))
             (cnt  (let lp ((xs toks) (i 0 :- :fixnum)) => :fixnum
                     (if (or (not (pair? xs)) (fx>= i lim)) i
                       (begin (s32vector-set! out-s32 i (:- (car xs) :fixnum))
                              (lp (cdr xs) (fx+ i 1)))))))
        (set! (suffix-automaton-span-drafter-last-neural? d) (fx> cnt 0))
        (set! (suffix-automaton-span-drafter-last-neural-us d) (fxmax 0 dtus))
        cnt))))

(def (%sad-draft! (self : suffix-automaton-span-drafter) _ctx-s32 _ctx-len (out-s32 : :s32vector) (cap : :fixnum)) => :fixnum
  (using (d self :- suffix-automaton-span-drafter)
    (set! d.last-neural? #f)
    (let ((lim (fxmin cap (fxmin d.max-gamma (s32vector-length out-s32)))))
      (if (fx<= lim 0)
        0
        (let-values (((min-n eff-cap) (%sad-effective-bounds d.hits d.miss-streak lim)))
          (let* ((n1 (:- (suffix-drafter-propose-into! d.sd eff-cap out-s32 0 min-n) :fixnum))
                 (n  (if (fx> n1 0)
                       n1
                       (let ((ns (%sad-try-salvage! self out-s32 eff-cap)))
                         (if (fx> ns 0)
                           ns
                           (if (and (engram-table? d.engram-opt) (fx>= d.ctx-len 4) (fx< d.miss-streak 2)
                                    (let ((nf (:- (engram-query-into!
                                                    (:- d.engram-opt engram-table)
                                                    d.ctx-ring d.ctx-len d.eng-toks d.eng-scores 1) :fixnum)))
                                      (and (fx> nf 0) (fx>= (u16vector-ref d.eng-scores 0) 940))))
                             (begin (s32vector-set! out-s32 0 (u32vector-ref d.eng-toks 0)) 1)
                             (%sad-try-neural! self out-s32 (fxmin lim 6))))))))
            (let ((rec-n (fxmin n (s32vector-length d.last-draft))))
              (do ((i 0 (fx+ i 1))) ((fx>= i rec-n))
                (s32vector-set! d.last-draft i (s32vector-ref out-s32 i)))
              (set! d.last-dn rec-n))
            n))))))

(def (%sad-ingest! (self : suffix-automaton-span-drafter) (tok : :fixnum)) => :void
  (using (d self :- suffix-automaton-span-drafter)
    (suffix-drafter-ingest! d.sd tok)
    (when (and (engram-table? d.engram-opt) (fx>= d.ctx-len 3))
      (let ((et (:- d.engram-opt engram-table)))
        (engram-insert! et d.ctx-ring (fx- d.ctx-len 3) 3 tok 895 0)
        (when (fx>= d.ctx-len 4)
          (engram-insert! et d.ctx-ring (fx- d.ctx-len 4) 4 tok 940 0))))
    (if (fx< d.ctx-len 8)
      (begin
        (s32vector-set! d.ctx-ring d.ctx-len tok)
        (set! d.ctx-len (fx+ d.ctx-len 1)))
      (begin
        (do ((i 0 (fx+ i 1))) ((fx>= i 7))
          (s32vector-set! d.ctx-ring i (s32vector-ref d.ctx-ring (fx+ i 1))))
        (s32vector-set! d.ctx-ring 7 tok))))
  (void))

(def (%sad-record-accept! (self : suffix-automaton-span-drafter) (drafted : :fixnum) (accepted : :fixnum)) => :void
  (using (d self :- suffix-automaton-span-drafter)
    (atomic-fxbox-fetch-add! d.drafted-b (fxmax 0 drafted) (memory-order relaxed))
    (atomic-fxbox-fetch-add! d.accepted-b (fxmax 0 accepted) (memory-order relaxed))
    (when (fx> drafted 0)
      (when d.last-neural?
        (let ((roi-ok? (and (fx>= accepted 2) (fx<= d.last-neural-us (fx* accepted 5000)))))
          (cond
            ((fx= d.neural-mode 0)
             (if roi-ok? (set! d.neural-mode 1)
               (let ((np (fx+ d.neural-probes 1)))
                 (set! d.neural-probes np)
                 (when (fx>= np 2) (set! d.neural-mode -1)))))
            ((and (fx= d.neural-mode 1) (not roi-ok?) (fx>= d.miss-streak 2))
             (set! d.neural-mode 0)))))
      (cond
        ((or (fx>= accepted 6) (and (fx>= accepted 3) (fx>= (fx* accepted 2) drafted)))
         (set! d.hits (fxmin 4 (fx+ d.hits 1)))
         (set! d.miss-streak 0))
        ((and (fx>= drafted 8) (fx<= accepted 2))
         (set! d.hits (fxmax 0 (fx- d.hits 1)))
         (set! d.miss-streak (fx+ d.miss-streak 1)))
        ((fx= accepted 0)
         (set! d.miss-streak (fx+ d.miss-streak 1)))
        (else
         (set! d.miss-streak (fxmax 0 (fx- d.miss-streak 1)))))
      ;; Capture rejected draft tail for zero-cost Diamond Hot-Suffix Salvage!
      (let ((rem (fx- d.last-dn accepted)))
        (if (fx>= rem 3)
          (let ((cap (fxmin rem (s32vector-length d.salvage-vec))))
            (do ((i 0 (fx+ i 1))) ((fx>= i cap))
              (s32vector-set! d.salvage-vec i (s32vector-ref d.last-draft (fx+ accepted i))))
            (set! d.salvage-len cap))
          (set! d.salvage-len 0)))))
  (void))

(implement SpanDrafterIface suffix-automaton-span-drafter
  (draft-span!    %sad-draft!)
  (ingest-token!  %sad-ingest!)
  (record-accept! %sad-record-accept!)
  (drafter-kind   (lambda (_self) 'suffix-automaton)))

(def (make-suffix-automaton-span-drafter-iface (sd #f) (max-gamma : :fixnum := 32)
                                               (engram-opt #f) (neural-fn #f))
  (SpanDrafterIface
    (make-suffix-automaton-span-drafter
      (or sd (make-suffix-drafter 2 8 8192)) (fxmax 1 (fxmin 64 max-gamma))
      (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      0 0 (make-s32vector 32 0) 0 (make-s32vector 32 0) 0
      engram-opt (make-s32vector 8 0) 0 (make-u32vector 4 0) (make-u16vector 4 0)
      neural-fn 0 0 #f 0)))

(defstruct closed-set-l2-span-drafter
  (ranker-core
   (temp       : :flonum)
   (seed       : :fixnum)
   (drafted-b  : :t)
   (accepted-b : :t))
  final: #t)

(def (%cs-draft! (self : closed-set-l2-span-drafter) (ctx-s32 : :s32vector) (ctx-len : :fixnum)
                 (out-s32 : :s32vector) (cap : :fixnum)) => :fixnum
  (using (d self :- closed-set-l2-span-drafter)
    (if (or (fx< ctx-len 2) (fx> ctx-len 16) (fx<= cap 0))
      0
      (if (not d.ranker-core)
        (begin
          (s32vector-set! out-s32 0 (s32vector-ref ctx-s32 0))
          1)
        (let-values (((best-tok _sc1 _sc2)
                      (latent-propagator-rank-closed-set d.ranker-core ctx-s32 ctx-len d.temp d.seed)))
          (if (fx>= best-tok 0)
            (begin
              (s32vector-set! out-s32 0 best-tok)
              1)
            0))))))

(def (%cs-record-accept! (self : closed-set-l2-span-drafter) (drafted : :fixnum) (accepted : :fixnum)) => :void
  (atomic-fxbox-fetch-add! (closed-set-l2-span-drafter-drafted-b self) (fxmax 0 drafted) (memory-order relaxed))
  (atomic-fxbox-fetch-add! (closed-set-l2-span-drafter-accepted-b self) (fxmax 0 accepted) (memory-order relaxed))
  (void))

(implement SpanDrafterIface closed-set-l2-span-drafter
  (draft-span!    %cs-draft!)
  (ingest-token!  (lambda (_self _tok) (void)))
  (record-accept! %cs-record-accept!)
  (drafter-kind   (lambda (_self) 'closed-set-l2)))

(def (make-closed-set-l2-span-drafter-iface (ranker-core #f) (temp : :flonum := 0.0) (seed : :fixnum := 42))
  (SpanDrafterIface
    (make-closed-set-l2-span-drafter
      ranker-core temp seed (make-atomic-fxbox 0) (make-atomic-fxbox 0))))

(defstruct bypass-span-drafter
  ((tag : :symbol))
  final: #t)

(implement SpanDrafterIface bypass-span-drafter
  (draft-span!    (lambda (_self _ctx _len _out _cap) 0))
  (ingest-token!  (lambda (_self _tok) (void)))
  (record-accept! (lambda (_self _d _a) (void)))
  (drafter-kind   (lambda (_self) 'cold-novelty-bypass)))

(def (make-bypass-span-drafter-iface)
  (SpanDrafterIface (make-bypass-span-drafter 'bypass)))

;; --- Concrete `final: #t` WaveActuator & SyncBufferSpanEmitter ---

(defstruct closure-wave-actuator
  ((fn : :procedure))
  final: #t)

(implement WaveActuatorIface closure-wave-actuator
  (exec-coalesced-wave!
    (lambda (self sync-s32 sync-n draft-s32 draft-n mcde-ok?)
      (:- ((closure-wave-actuator-fn self) sync-s32 sync-n draft-s32 draft-n mcde-ok?) :vector))))

(def (make-closure-wave-actuator-iface (fn : :procedure))
  (WaveActuatorIface (make-closure-wave-actuator fn)))

(defstruct sync-buffer-span-emitter
  ((chunks-rev  : :list)
   (frame-count : :fixnum)
   (byte-count  : :fixnum)
   (done-b      : :t)       ;; atomic-fxbox exact-once DONE fence
   (final-meta  : :t)
   (tool-calls  : :t))
  final: #t)

(def (%sync-emit-delta! (self : sync-buffer-span-emitter) _req-id _model _is-chat? (text : :string)) => :fixnum
  (let ((n (string-length text)))
    (when (fx> n 0)
      (set! (sync-buffer-span-emitter-chunks-rev self)
            (cons text (sync-buffer-span-emitter-chunks-rev self)))
      (set! (sync-buffer-span-emitter-frame-count self)
            (fx+ (sync-buffer-span-emitter-frame-count self) 1))
      (set! (sync-buffer-span-emitter-byte-count self)
            (fx+ (sync-buffer-span-emitter-byte-count self) n)))
    n))

(def (%sync-emit-tool! (self : sync-buffer-span-emitter) _req-id _model tcalls meta _usage) => :fixnum
  (set! (sync-buffer-span-emitter-tool-calls self) tcalls)
  (set! (sync-buffer-span-emitter-final-meta self) meta)
  (set! (sync-buffer-span-emitter-frame-count self)
        (fx+ (sync-buffer-span-emitter-frame-count self) 1))
  1)

(def (%sync-emit-final! (self : sync-buffer-span-emitter) _req-id _model _is-chat? _reason meta _usage) => :fixnum
  (set! (sync-buffer-span-emitter-final-meta self) meta)
  (set! (sync-buffer-span-emitter-frame-count self)
        (fx+ (sync-buffer-span-emitter-frame-count self) 1))
  1)

(def (%sync-emit-done! (self : sync-buffer-span-emitter)) => :fixnum
  (if (fx= (atomic-fxbox-swap! (sync-buffer-span-emitter-done-b self) 1 (memory-order acquire-release)) 0)
    1
    0))

(implement SpanEmitterIface sync-buffer-span-emitter
  (emit-delta!      %sync-emit-delta!)
  (emit-tool-delta! %sync-emit-tool!)
  (emit-final!      %sync-emit-final!)
  (emit-done!       %sync-emit-done!))

(def (make-sync-buffer-span-emitter-iface)
  (let ((raw (make-sync-buffer-span-emitter '() 0 0 (make-atomic-fxbox 0) #f #f)))
    (values (SpanEmitterIface raw) raw)))

(def (sync-buffer-emitter-text (raw : sync-buffer-span-emitter)) => :string
  (let ((xs (reverse (sync-buffer-span-emitter-chunks-rev raw))))
    (if (null? xs) "" (apply string-append xs))))

(def (sync-buffer-emitter-done-count (raw : sync-buffer-span-emitter)) => :fixnum
  (atomic-fxbox-ref (sync-buffer-span-emitter-done-b raw) (memory-order acquire)))

(def (sync-buffer-emitter-frame-count (raw : sync-buffer-span-emitter)) => :fixnum
  (sync-buffer-span-emitter-frame-count raw))

;; ============================================================================
;; 2. Typed Request Signal Summary, Turn Span Plan & Wave Admission Records
;; ============================================================================

(defstruct request-signal-summary
  ((has-tools?           : :boolean)
   (has-response-format? : :boolean)
   (code-fence-count     : :fixnum)
   (has-diff-markers?    : :boolean)
   (enable-thinking?     : :boolean)
   (explicit-cold?       : :boolean)
   (message-count        : :fixnum)
   (prompt-bytes         : :fixnum)
   (temperature          : :flonum)
   (n-choices            : :fixnum))
  transparent: #t
  final: #t)

(defstruct turn-span-plan
  ((regime-name       : :symbol)
   (regime-proto      : :t)
   (cone-mask         : :fixnum)
   (system-cone-hash  : :fixnum)
   (file-cone-hash    : :fixnum)
   (history-cone-hash : :fixnum)
   (intent-cone-hash  : :fixnum)
   (cold-bypass?      : :boolean)
   (r0-enabled?       : :boolean)
   (r1-forced-enabled? : :boolean)
   (r2-draft-enabled? : :boolean)
   (mcde-enabled?     : :boolean)
   (recurrent-model?  : :boolean)
   (max-sync-chunk    : :fixnum)
   (max-draft-gamma   : :fixnum)
   (lease-vec-4d      : :s64vector)
   (span-oracle       : :t)     ;; `SpanOracleIface`
   (span-drafter      : :t))    ;; `SpanDrafterIface`
  final: #t)

(defstruct wave-admission-request
  ((uma-mib         : :fixnum)
   (vsync-us        : :fixnum)
   (thermal-mw      : :fixnum)
   (slots           : :fixnum)
   (dred-epoch      : :fixnum)
   (expected-epoch  : :fixnum)
   (backbone-safe?  : :boolean))
  transparent: #t
  final: #t)

;; ============================================================================
;; 3. Plane-1 Orthogonal POO Serving Regimes (`.mix` Only, Zero `.cc`)
;; ============================================================================

(def CodingEditRegime.
  (.mix (.o feature-name:        'coding-edit-serving-regime
            implementation-name: 'file-cone-suffix-diamond-forced-span-regime
            regime-symbol:       'coding-edit
            cold-bypass?:        #f
            r0-enabled?:         #t
            r1-forced-enabled?:  #t
            r2-draft-enabled?:   #t
            mcde-enabled?:       #t
            default-draft-gamma: 32
            default-vsync-us:    1200)
        ServingRegimeBase.))

(def ToolCallRegime.
  (.mix (.o feature-name:        'tool-call-serving-regime
            implementation-name: 'byte-dfa-forced-first-closed-set-l2-regime
            regime-symbol:       'tool-call
            cold-bypass?:        #f
            r0-enabled?:         #t
            r1-forced-enabled?:  #t
            r2-draft-enabled?:   #t
            mcde-enabled?:       #t
            default-draft-gamma: 16
            default-vsync-us:    1000)
        ServingRegimeBase.))

(def OpenReasoningRegime.
  (.mix (.o feature-name:        'open-reasoning-serving-regime
            implementation-name: 'causal-cone-mcde-actor-fork-reasoning-regime
            regime-symbol:       'open-reasoning
            cold-bypass?:        #f
            r0-enabled?:         #t
            r1-forced-enabled?:  #t
            r2-draft-enabled?:   #t
            mcde-enabled?:       #t
            default-draft-gamma: 15
            default-vsync-us:    1400)
        ServingRegimeBase.))

(def ColdNoveltyRegime.
  (.mix (.o feature-name:        'cold-novelty-serving-regime
            implementation-name: 'blue-r1-zero-cascade-tax-direct-mcde-regime
            regime-symbol:       'cold-novelty
            cold-bypass?:        #t
            r0-enabled?:         #f
            r1-forced-enabled?:  #f
            r2-draft-enabled?:   #f
            mcde-enabled?:       #t
            default-draft-gamma: 0
            default-vsync-us:    1500)
        ServingRegimeBase.))

(.def (SpanServingEngineBase. self [AlgorithmEngineBase.])
  feature-name:        'entropy-driven-span-first-serving-engine
  implementation-name: 'pure-scheme-clos-mop-span-serving-engine
  zero-ulp-exact?:     #t)

(.def (SpanServingAdmissionPolicyBase. self [AlgorithmEngineBase.])
  feature-name:        'span-serving-wave-admission-policy
  implementation-name: 'four-dim-lease-and-quadruple-epoch-admission-policy
  zero-ulp-exact?:     #t
  max-vsync-wave-us:   1500)

(def DefaultSpanServingEngine.
  (.mix (.o feature-name:        'default-span-serving-engine
            implementation-name: 'kontinuum-post-bandwidth-span-kernel-engine)
        SpanServingEngineBase.))

;; ============================================================================
;; 4. Plane-1 Open Domain CLOS-MOP Generics + Telemetry
;; ============================================================================

(def default-serving-regime-telemetry-sink
  (make-still-telemetry-sink
    16
    '(regime-classify-calls
      regime-coding-edit
      regime-tool-call
      regime-open-reasoning
      regime-cold-novelty
      plan-compiles
      wave-admits
      wave-rejects)))

(.def (ServingRegimeTelemetryCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'serving-regime-mop-telemetry
  implementation-name: 'still-slab-backed-serving-regime-mop-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-serving-regime-telemetry-sink)

(.defgeneric classify-serving-regime (engine summary))
(.defgeneric compile-turn-span-plan (engine regime turn-ctx))
(.defgeneric admit-serving-wave? (policy lease-ledger wave-req)
  (method-combination contract-and))
(.defgeneric select-span-drafter (regime oracle-ctx))
(.defgeneric collect-serving-diagnostics (policy state)
  (method-combination policy-append))

(def (%record-regime-sym! (sym : :symbol)) => :void
  (telemetry-sink-record-slot! default-serving-regime-telemetry-sink 0 1)
  (case sym
    ((coding-edit)    (telemetry-sink-record-slot! default-serving-regime-telemetry-sink 1 1))
    ((tool-call)      (telemetry-sink-record-slot! default-serving-regime-telemetry-sink 2 1))
    ((open-reasoning) (telemetry-sink-record-slot! default-serving-regime-telemetry-sink 3 1))
    (else             (telemetry-sink-record-slot! default-serving-regime-telemetry-sink 4 1)))
  (void))

;; Primary CLOS classifier over `SpanServingEngineBase.` + `request-signal-summary`.
(defmethod/tracked (classify-serving-regime (eng (prototype SpanServingEngineBase.)) summary)
  (using (s summary :- request-signal-summary)
    (let ((reg (cond
                (s.explicit-cold?
                 ColdNoveltyRegime.)
                ((or s.has-tools? s.has-response-format?)
                 ToolCallRegime.)
                ((or s.has-diff-markers? (fx>= s.code-fence-count 1))
                 CodingEditRegime.)
                ((or s.enable-thinking? (fx>= s.message-count 3))
                 OpenReasoningRegime.)
                (else
                 ColdNoveltyRegime.))))
      (%record-regime-sym! (.@ reg regime-symbol))
      reg)))

;; Open CLOS drafter selector dispatched on the concrete ServingRegime prototype.
(defmethod/tracked (select-span-drafter (reg (prototype CodingEditRegime.)) oracle-ctx)
  (let ((sd (and (list? oracle-ctx) (let ((p (assq 'suffix-drafter oracle-ctx))) (and p (cdr p)))))
        (eg (and (list? oracle-ctx) (let ((p (assq 'engram-table oracle-ctx))) (and p (cdr p)))))
        (nf (and (list? oracle-ctx) (let ((p (assq 'neural-draft-fn oracle-ctx))) (and p (cdr p))))))
    (make-suffix-automaton-span-drafter-iface sd 32 eg nf)))

(defmethod/tracked (select-span-drafter (reg (prototype ToolCallRegime.)) oracle-ctx)
  (let ((rk (and (list? oracle-ctx) (let ((p (assq 'l2-ranker oracle-ctx))) (and p (cdr p)))))
        (tp (and (list? oracle-ctx) (let ((p (assq 'temperature oracle-ctx))) (and p (cdr p))))))
    (make-closed-set-l2-span-drafter-iface rk (if (flonum? tp) tp 0.0) 42)))

(defmethod/tracked (select-span-drafter (reg (prototype OpenReasoningRegime.)) oracle-ctx)
  (let ((sd (and (list? oracle-ctx) (let ((p (assq 'suffix-drafter oracle-ctx))) (and p (cdr p)))))
        (eg (and (list? oracle-ctx) (let ((p (assq 'engram-table oracle-ctx))) (and p (cdr p)))))
        (nf (and (list? oracle-ctx) (let ((p (assq 'neural-draft-fn oracle-ctx))) (and p (cdr p))))))
    (make-suffix-automaton-span-drafter-iface sd 16 eg nf)))

(defmethod/tracked (select-span-drafter (reg (prototype ColdNoveltyRegime.)) _oracle-ctx)
  (make-bypass-span-drafter-iface))

(def (%ctx-ref ctx k d)
  (let ((p (and (list? ctx) (assq k ctx))))
    (if p (cdr p) d)))

;; 2-argument CLOS multi-dispatch `(engine, regime)` lowering into immutable `turn-span-plan`.
(defmethod/tracked (compile-turn-span-plan (eng (prototype SpanServingEngineBase.))
                                           (reg (prototype ServingRegimeBase.))
                                           turn-ctx)
  (telemetry-sink-record-slot! default-serving-regime-telemetry-sink 5 1)
  (let* ((sym      (.@ reg regime-symbol))
         (cold?    (and (.@ reg cold-bypass?) #t))
         (r0?      (and (.@ reg r0-enabled?) #t))
         (r1?      (and (.@ reg r1-forced-enabled?) #t))
         (r2?      (and (.@ reg r2-draft-enabled?) #t))
         (mcde?    (and (.@ reg mcde-enabled?) #t))
         (rec?     (and (%ctx-ref turn-ctx 'recurrent-model? #f) #t))
         (sync-cap (if rec? 4 (fxmax 4 (fxmin 64 (%ctx-ref turn-ctx 'max-sync-chunk 32)))))
         (gamma    (if cold? 0 (fxmax 0 (fxmin 64 (.@ reg default-draft-gamma)))))
         (oracle   (if cold?
                     (make-noop-span-oracle-iface)
                     (or (%ctx-ref turn-ctx 'span-oracle #f) (make-noop-span-oracle-iface))))
         (drafter  (select-span-drafter reg turn-ctx))
         (lvec     (s64vector (%ctx-ref turn-ctx 'uma-mib 64)
                              (.@ reg default-vsync-us)
                              (%ctx-ref turn-ctx 'thermal-mw 2500)
                              1)))
    (make-turn-span-plan
      sym reg
      (%ctx-ref turn-ctx 'cone-mask 0)
      (%ctx-ref turn-ctx 'system-cone-hash 0)
      (%ctx-ref turn-ctx 'file-cone-hash 0)
      (%ctx-ref turn-ctx 'history-cone-hash 0)
      (%ctx-ref turn-ctx 'intent-cone-hash 0)
      cold? r0? r1? r2? mcde? rec?
      sync-cap gamma lvec oracle drafter)))

;; Fail-closed `contract-and` wave admission checking 4D lease, VSync bound,
;; quadruple-epoch coherency, and 12-engine backbone safety.
(defmethod/tracked (admit-serving-wave? (pol (prototype SpanServingAdmissionPolicyBase.))
                                        lease-ledger
                                        wave-req)
  (qualifier (contract-and))
  (using (w wave-req :- wave-admission-request)
    (let ((ok? (and w.backbone-safe?
                    (fx> w.vsync-us 0)
                    (fx<= w.vsync-us (.@ pol max-vsync-wave-us))
                    (fx= w.dred-epoch w.expected-epoch)
                    (or (not (resource-lease-ledger? lease-ledger))
                        (and (not (lease-ledger-closed? lease-ledger))
                             (lease-ledger-conserved-fast? lease-ledger))))))
      (telemetry-sink-record-slot! default-serving-regime-telemetry-sink (if ok? 6 7) 1)
      ok?)))

(defmethod/tracked (collect-serving-diagnostics (pol (prototype SpanServingAdmissionPolicyBase.)) _state)
  (qualifier policy-append)
  (let-values (((c-cls _s0 _m0 _l0) (telemetry-sink-read-slot default-serving-regime-telemetry-sink 0))
               ((c-cod _s1 _m1 _l1) (telemetry-sink-read-slot default-serving-regime-telemetry-sink 1))
               ((c-tol _s2 _m2 _l2) (telemetry-sink-read-slot default-serving-regime-telemetry-sink 2))
               ((c-rsn _s3 _m3 _l3) (telemetry-sink-read-slot default-serving-regime-telemetry-sink 3))
               ((c-cld _s4 _m4 _l4) (telemetry-sink-read-slot default-serving-regime-telemetry-sink 4))
               ((c-pln _s5 _m5 _l5) (telemetry-sink-read-slot default-serving-regime-telemetry-sink 5))
               ((c-adm _s6 _m6 _l6) (telemetry-sink-read-slot default-serving-regime-telemetry-sink 6))
               ((c-rej _s7 _m7 _l7) (telemetry-sink-read-slot default-serving-regime-telemetry-sink 7)))
    (list (cons 'regime-classify-calls c-cls)
          (cons 'regime-coding-edit    c-cod)
          (cons 'regime-tool-call      c-tol)
          (cons 'regime-open-reasoning c-rsn)
          (cons 'regime-cold-novelty   c-cld)
          (cons 'plan-compiles         c-pln)
          (cons 'wave-admits           c-adm)
          (cons 'wave-rejects          c-rej))))

;; ============================================================================
;; 5. Plane-2 Lock-Free Atomic CLOS Epoch Fast Regime Classifier (<10 ns, 0 B/op)
;; ============================================================================

(def %classify-epoch-box (clos-epoch-box-for 'classify-serving-regime))
(def %classify-base-epoch
  (atomic-fxbox-ref %classify-epoch-box (memory-order acquire)))
(def %admit-wave-epoch-box (clos-epoch-box-for 'admit-serving-wave?))
(def %admit-wave-base-epoch
  (atomic-fxbox-ref %admit-wave-epoch-box (memory-order acquire)))
(def %default-max-vsync-wave-us
  (:- (.@ SpanServingAdmissionPolicyBase. max-vsync-wave-us) :fixnum))
(def %serving-regime-clos-mu (make-mutex 'serving-regime-clos-fallback))

;; Fast hot-path classifier: checks lock-free atomic CLOS method epoch box
;; (`0 B/op`, `<10 ns`) when `engine` is `DefaultSpanServingEngine.` AND no
;; downstream module has extended `classify-serving-regime`; the instant ANY
;; downstream `defmethod/tracked` bumps `%classify-epoch-box`, every subsequent
;; call dispatches through the open CLOS generic `classify-serving-regime`!
(def (classify-serving-regime-fast engine (summary : request-signal-summary))
  (let ((cur-ep (atomic-fxbox-ref %classify-epoch-box (memory-order acquire))))
    (if (and (eq? engine DefaultSpanServingEngine.) (##fx= cur-ep %classify-base-epoch))
      (using (s summary :- request-signal-summary)
        (cond
         (s.explicit-cold?                              ColdNoveltyRegime.)
         ((or s.has-tools? s.has-response-format?)      ToolCallRegime.)
         ((or s.has-diff-markers? (fx>= s.code-fence-count 1)) CodingEditRegime.)
         ((or s.enable-thinking? (fx>= s.message-count 3)) OpenReasoningRegime.)
         (else                                          ColdNoveltyRegime.)))
      (with-owned-mutex-wait %serving-regime-clos-mu
        (classify-serving-regime engine summary)))))

;; Plane-2 lock-free hardware-dynamic True-SMP safe wave admission fast path!
;; Eliminates concurrent POO lazy-slot realization races across all host SMP cores
;; while preserving full open CLOS-MOP extensibility on any downstream override.
(def (admit-serving-wave?-fast pol lease-ledger (wave-req : wave-admission-request)) => :boolean
  (if (and (eq? pol SpanServingAdmissionPolicyBase.)
           (##fx= (atomic-fxbox-ref %admit-wave-epoch-box (memory-order acquire))
                  %admit-wave-base-epoch))
    (using (w wave-req :- wave-admission-request)
      (let ((ok? (and w.backbone-safe?
                      (fx> w.vsync-us 0)
                      (fx<= w.vsync-us %default-max-vsync-wave-us)
                      (fx= w.dred-epoch w.expected-epoch)
                      (or (not (resource-lease-ledger? lease-ledger))
                          (and (not (lease-ledger-closed? lease-ledger))
                               (lease-ledger-conserved-fast? lease-ledger))))))
        (telemetry-sink-record-slot! default-serving-regime-telemetry-sink (if ok? 6 7) 1)
        ok?))
    (:- (with-owned-mutex-wait %serving-regime-clos-mu
          (admit-serving-wave? pol lease-ledger wave-req))
        :boolean)))
