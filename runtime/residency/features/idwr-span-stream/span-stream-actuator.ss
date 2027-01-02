;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; IDWR Span-Stream TCP Emitter, Metal Wave Actuator, Trace-JIT & Weight-Wiring Hooks
;;; (`runtime/residency/features/idwr-span-stream/span-stream-actuator.ss`).
;;;
;;; Extracted from `span-stream.ss` in Vyzo Gerbil Scheme style (`< 360` LOC).

(import :std/interface
        :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/residency/features/span-serving-actors/actor
                 start-span-kernel-supervisor!)
        (only-in :tao3k/kontinuum/runtime/residency/features/span-serving-actors/turn-exec
                 execute-span-turn-actor! make-span-turn-request)
        :tao3k/kontinuum/std/algorithms/suffix-automaton
        (only-in :tao3k/kontinuum/std/algorithms/serving-acceleration-policy
                 trace-jit-slot-scope-valid?)
        "weight-wiring-scheduler.ss"
        "../idwr-tape-prewarm/tape-prewarm.ss"
        "../idwr-natural-fork/natural-fork.ss"
        "spine-slab-ledger.ss"
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/trace-jit-wave-coupling
                 trace-jit-wave-bridge? create-trace-jit-wave-bridge trace-jit-bridge-set-eos-ids!)
        :tao3k/kontinuum/models/mtl-graph/registry
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 c4-rewriter-stack? rewriter-stack-upgrade-deferred-arena!)
        :tao3k/kontinuum/runtime/epistemic-collapse/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/residency/features/span-serving-actors/effects
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/core
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-port-write-subu8vector!)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-box-update! atomic-fxbox-try-transition!)
        "./span-stream-state.ss")

(export
  full-rt-worker-sync-spine-anchors-locked!
  full-rt-worker-invalidate-trace-jit-locked!
  full-rt-worker-ensure-trace-jit-locked!
  full-rt-worker-cancel-and-drain-prefetch-locked!
  full-rt-worker-spawn-weight-wiring-locked!
  full-rt-worker-resume-weight-wiring-locked!
  full-rt-worker-wiring-stats
  full-rt-worker-upgrade-arena-locked!
  full-rt-worker-run-span-first-stream!)

;; ============================================================================
;; 1. Zero-Alloc IDWR TCP SpanEmitter & Guarded Metal WaveActuator
;; ============================================================================

(defstruct idwr-tcp-span-emitter
  (conn
   (seq            : :fixnum)
   (op-code        : :fixnum)
   (tok-status     : :fixnum)
   (enc-frame-fn   : :procedure)
   (write-frame-fn : :procedure)
   (wave-buf       : :u8vector)
   (wave-pos       : :fixnum)
   (step-cnt       : :fixnum)
   (rss-mb         : :fixnum)
   step-cnt-box
   broken-b
   cancel-flag-b)
  final: #t)

(def (%idwr-em-flush! (em : idwr-tcp-span-emitter)) => :void
  (using (e em :- idwr-tcp-span-emitter)
    (when (and (fx> e.wave-pos 0) (fx= (atomic-fxbox-ref e.broken-b (memory-order acquire)) 0))
      (let ((n e.wave-pos))
        (set! e.wave-pos 0)
        (with-catch
          (lambda (_ex)
            (atomic-fxbox-try-transition! e.broken-b 0 1)
            (atomic-fxbox-set! e.cancel-flag-b 1 (memory-order release)))
          (lambda ()
            (host-port-write-subu8vector! e.wave-buf 0 n e.conn)
            (force-output e.conn))))))
  (void))

(def (%idwr-em-delta! (self : idwr-tcp-span-emitter) _req _mod _chat? (text : :string)) => :fixnum
  (using (e self :- idwr-tcp-span-emitter)
    (if (or (fx<= (string-length text) 0)
            (not (fx= (atomic-fxbox-ref e.broken-b (memory-order acquire)) 0)))
      0
      (let* ((u8   (string->utf8 text))
             (plen (u8vector-length u8))
             (need (fx+ 64 plen))
             (hdr  (:- (e.enc-frame-fn e.op-code e.seq e.tok-status
                                       (list 0 e.step-cnt plen e.rss-mb))
                       :u8vector)))
        (set! e.step-cnt (fx+ e.step-cnt 1))
        (atomic-box-update! e.step-cnt-box (lambda (cur) (+ cur 1)))
        (when (fx> (fx+ e.wave-pos need) (u8vector-length e.wave-buf))
          (%idwr-em-flush! self))
        (when (fx= (atomic-fxbox-ref e.broken-b (memory-order acquire)) 0)
          (if (fx> need (u8vector-length e.wave-buf))
            (with-catch
              (lambda (_ex)
                (atomic-fxbox-try-transition! e.broken-b 0 1)
                (atomic-fxbox-set! e.cancel-flag-b 1 (memory-order release)))
              (lambda () (e.write-frame-fn e.conn hdr u8 plen) (force-output e.conn)))
            (let ((off e.wave-pos))
              (subu8vector-move! hdr 0 64 e.wave-buf off)
              (when (fx> plen 0) (subu8vector-move! u8 0 plen e.wave-buf (fx+ off 64)))
              (set! e.wave-pos (fx+ off need))
              (%idwr-em-flush! self))))
        plen))))

(implement SpanEmitterIface idwr-tcp-span-emitter
  (emit-delta!      %idwr-em-delta!)
  (emit-tool-delta! (lambda (_s _r _m _tc _mt _us) 0))
  (emit-final!      (lambda (s _r _m _c _rsn _mt _us) (%idwr-em-flush! s) 0))
  (emit-done!       (lambda (s) (%idwr-em-flush! s) 0)))

(defstruct idwr-metal-wave-actuator
  ((w          : full-rt-worker-ctx)
   (bk         : decode-backend)
   prog
   tenc
   (eos-ids    : :list)
   (pending    : :fixnum)
   (step-seed  : :fixnum)
   (temp       : :flonum)
   (toks-in    : :s32vector)
   (toks-out   : :s32vector)
   (wave-bytes : :integer))
  final: #t)

(def (%idwr-ensure-toks-cap! (a : idwr-metal-wave-actuator) (need : :fixnum)) => :void
  (using (act a :- idwr-metal-wave-actuator)
    (when (fx> need (s32vector-length act.toks-in))
      (let ((cap (fxmax 64 need)))
        (set! act.toks-in (make-s32vector cap 0))
        (set! act.toks-out (make-s32vector cap -1)))))
  (void))

(def (%idwr-act-wave! (self : idwr-metal-wave-actuator)
                      sync-s32 sync-n draft-s32 draft-n _mcde-ok?)
  (using (a self :- idwr-metal-wave-actuator)
    (let* ((w      a.w)
           (sn-lim (if (s32vector? sync-s32) (s32vector-length (:- sync-s32 :s32vector)) 0))
           (dn-lim (if (s32vector? draft-s32) (s32vector-length (:- draft-s32 :s32vector)) 0))
           (sn     (fxmax 0 (fxmin (:- sync-n :fixnum) sn-lim)))
           (dn     (fxmax 0 (fxmin (:- draft-n :fixnum) dn-lim)))
           (_grow  (%idwr-ensure-toks-cap! self (fxmax sn (fx+ 1 dn))))
           (budget (residency-wave-guard-snapshot-budget #f (fxmax 1 dn) #f #f 'primary-gen)))
      (if (not (residency-wave-budget-admit-gpu-wave? budget))
        (vector 0 -1 0 #f 0)
        (let ((sync-ok?
               (if (fx<= sn 0)
                 #t
                 (let ((rc (residency-wave-guard-execute!
                             (lambda ()
                               (s32vector-set! a.toks-in 0 a.pending)
                               (let cp ((i 0 :- :fixnum))
                                 (when (fx< i (fx- sn 1))
                                   (s32vector-set! a.toks-in (fx+ i 1)
                                                   (s32vector-ref (:- sync-s32 :s32vector) i))
                                   (cp (fx+ i 1))))
                               (gpu-prog-sync-forced-span! a.prog a.tenc a.toks-in sn 0))
                             (lambda (_d) -99) #f 'primary-gen)))
                   (if (fx>= (:- rc :fixnum) 0)
                     (begin
                       (let rec ((i 0 :- :fixnum))
                         (when (fx< i sn)
                           (set! (full-rt-worker-ctx-live-kv-rev w)
                                 (cons (s32vector-ref a.toks-in i) (full-rt-worker-ctx-live-kv-rev w)))
                           (rec (fx+ i 1))))
                       (set! (full-rt-worker-ctx-live-kv-len w)
                             (fx+ (full-rt-worker-ctx-live-kv-len w) sn))
                       (set! a.pending (s32vector-ref (:- sync-s32 :s32vector) (fx- sn 1)))
                       #t)
                     #f)))))
          (if (not sync-ok?)
            (vector 0 -1 0 #f 0)
            (let* ((cur-p   (:- ((decode-backend-pos-fn a.bk)) :fixnum))
                   (max-s   (:- ((decode-backend-max-seq-fn a.bk)) :fixnum))
                   (seq-rem (fxmax 0 (fx- max-s 1 cur-p)))
                   (raw-dn  (fxmin dn (fxmin (residency-wave-budget-max-gamma budget) (fxmin 31 seq-rem))))
                   (eff-dn  (cond
                              ((and (fx>= raw-dn 8) (fx<= raw-dn 10)) 7)
                              ((and (fx>= raw-dn 16) (fx<= raw-dn 26)) 15)
                              (else raw-dn)))
                   (sd      a.step-seed))
              (set! a.step-seed (fx+ sd 1))
              (cond
                ((fx<= seq-rem 0) (vector 0 (car a.eos-ids) 0 #f 0))
                ((fx= eff-dn 0)
                 (let ((res (residency-wave-guard-execute!
                              (lambda ()
                                (let-values (((nt nanf) ((decode-backend-step-fn a.bk) a.pending a.temp sd)))
                                  (cons nt nanf)))
                              (lambda (_d) (cons -1 1)) #f 'primary-gen)))
                   (let ((nt (:- (car res) :fixnum)) (nanf (:- (cdr res) :fixnum)))
                     (if (or (fx< nt 0) (not (fx= nanf 0)))
                       (vector 0 -1 0 #f 0)
                       (begin
                         (set! (full-rt-worker-ctx-live-kv-rev w)
                               (cons a.pending (full-rt-worker-ctx-live-kv-rev w)))
                         (set! (full-rt-worker-ctx-live-kv-len w)
                               (fx+ (full-rt-worker-ctx-live-kv-len w) 1))
                         (set! a.pending nt)
                         (vector 0 nt 220 #f a.wave-bytes))))))
                (else
                 (let ((bn (fx+ 1 eff-dn)))
                   (s32vector-set! a.toks-in 0 a.pending)
                   (let cp ((i 0 :- :fixnum))
                     (when (fx< i eff-dn)
                       (s32vector-set! a.toks-in (fx+ i 1) (s32vector-ref (:- draft-s32 :s32vector) i))
                       (cp (fx+ i 1))))
                   (let ((res (residency-wave-guard-execute!
                                (lambda ()
                                  (let-values (((na nanf)
                                                ((decode-backend-verify-batch-fn a.bk)
                                                 a.toks-in bn a.temp sd a.toks-out)))
                                    (cons na nanf)))
                                (lambda (_d) (cons 0 1)) #f 'primary-gen)))
                     (let ((na (:- (car res) :fixnum)) (nanf (:- (cdr res) :fixnum)))
                       (if (or (fx<= na 0) (not (fx= nanf 0)))
                         (vector 0 -1 0 #f 0)
                         (let* ((acc (fxmax 0 (fxmin eff-dn (fx- na 1))))
                                (bt  (s32vector-ref a.toks-out acc)))
                           (let rec ((i 0 :- :fixnum))
                             (when (fx< i na)
                               (set! (full-rt-worker-ctx-live-kv-rev w)
                                     (cons (s32vector-ref a.toks-in i) (full-rt-worker-ctx-live-kv-rev w)))
                               (rec (fx+ i 1))))
                           (set! (full-rt-worker-ctx-live-kv-len w)
                                 (fx+ (full-rt-worker-ctx-live-kv-len w) na))
                           (set! a.pending bt)
                           (vector acc bt (if (fx> acc 0) 60 220) #f a.wave-bytes)))))))))))))))

(implement WaveActuatorIface idwr-metal-wave-actuator
  (exec-coalesced-wave! %idwr-act-wave!))

;; ============================================================================
;; 2. Span-First Stream Runner, Trace-JIT & Weight-Wiring Hooks
;; ============================================================================

(def (full-rt-worker-run-span-first-stream! (st : full-rt-worker-ctx)
                                            (bk : decode-backend)
                                            conn (seq : :fixnum)
                                            (op-code : :fixnum) (tok-status : :fixnum)
                                            (enc-frame-fn : :procedure) (write-frame-fn : :procedure)
                                            (wave-buf : :u8vector) (out-u8 : :u8vector)
                                            (rss0 : :fixnum) step-cnt-box
                                            (max-toks : :fixnum) (temp : :flonum) (seed : :fixnum))
  (let* ((rt    (full-rt-worker-ctx-rt st))
         (t-sp0 (host-clock-now-s))
         (sup   (or (full-rt-worker-ctx-span-sup st)
                    (let ((s (start-span-kernel-supervisor!)))
                      (set! (full-rt-worker-ctx-span-sup st) s)
                      s)))
         (pids  (model-session-last-prompt-ids rt))
         (sd    (suffix-drafter-ingest-list! (make-suffix-drafter 2 8 8192)
                  (if (list? pids) pids '())))
         (plan  (compile-turn-span-plan
                  DefaultSpanServingEngine. CodingEditRegime.
                  `((suffix-drafter . ,sd) (temperature . ,temp))))
         (brk-b (make-atomic-fxbox 0))
         (cnc-b (make-atomic-fxbox 0))
         (em-raw (make-idwr-tcp-span-emitter
                   conn seq op-code tok-status enc-frame-fn write-frame-fn
                   wave-buf 0 0 rss0 step-cnt-box brk-b cnc-b))
         (prog  (model-session-graph rt))
         (eoss  (let ((es (model-session-eos-ids rt))) (if (pair? es) es '(-1))))
         (act-raw (make-idwr-metal-wave-actuator
                    st bk prog (make-metal-tape-encoder prog) eoss
                    (:- (model-session-next-input-tok rt) :fixnum)
                    seed temp (make-s32vector 64 0) (make-s32vector 64 -1)
                    2300000000))
         (dec-fn (lambda (tid)
                   (if (or (not (fixnum? tid)) (fx< tid 0))
                     ""
                     (let ((pl (:- (model-session-decode-token->utf8! rt tid #f out-u8) :fixnum)))
                       (if (fx> pl 0) (utf8->string (subu8vector out-u8 0 pl)) "")))))
         (rcpt  (execute-span-turn-actor!
                  sup
                  (make-span-turn-request
                    (string-append "idwr-" (number->string seq))
                    "idwr-metal" #t max-toks 1
                    (:- (model-session-next-input-tok rt) :fixnum)
                    plan (SpanEmitterIface em-raw) (WaveActuatorIface act-raw)
                    dec-fn #f #f cnc-b eoss '()
                    2300000000 0 36 0 10.0 2.0 0.5)))
         (sp-ms (inexact->exact (round (* (- (host-clock-now-s) t-sp0) 1000.0))))
         (gtoks (span-turn-receipt-total-tokens rcpt))
         (gwvs  (span-turn-receipt-gpu-waves rcpt))
         (r2acc (span-turn-receipt-r2-draft-accepted rcpt))
         (tau100 (inexact->exact (round (* (/ (exact->inexact (fxmax 1 gtoks))
                                              (exact->inexact (fxmax 1 gwvs))) 100.0)))))
    (values (vector gtoks gwvs r2acc r2acc tau100 sp-ms)
            (not (fx= (atomic-fxbox-ref brk-b (memory-order acquire)) 0)))))

;; Fail-closed cross-model Trace-JIT & Law 26 Stratum-Spine Slab invalidation on slot hot-swap.
(def (full-rt-worker-invalidate-trace-jit-locked! (st : full-rt-worker-ctx)) => :void
  (slot-spine-slab-ledger-clear! (full-rt-worker-ctx-spine-slab-ledger st))
  (set! (full-rt-worker-ctx-trace-jit st) #f)
  (set! (full-rt-worker-ctx-trace-jit-slot st) 0)
  (set! (full-rt-worker-ctx-trace-jit-vocab st) 0)
  (void))

;; Law 25/26 multi-branch Host-RAM stratum-spine & Super32 anchor sync (`SAC-22`/`SAC-25`).
(def (full-rt-worker-sync-spine-anchors-locked!
       (st : full-rt-worker-ctx) (req-slot : :fixnum) (saved-toks : :fixnum) (total-toks : :fixnum)
       (turns-str : :string := "") (think? : :boolean := #f)) => :fixnum
  (let* ((rt   (full-rt-worker-ctx-rt st)) (pids (if rt (model-session-last-prompt-ids rt) '()))
         (ack  (full-rt-worker-ctx-prefix-evict-ack st))
         (evp? (not (fx= (:- (atomic-fxbox-ref (full-rt-worker-ctx-prefix-evict-req-b st) (memory-order acquire)) :fixnum) ack))))
    (slot-spine-slab-ledger-sync-anchors!
      (full-rt-worker-ctx-spine-slab-ledger st) (full-rt-worker-ctx-c4-stack st)
      req-slot (full-rt-worker-ctx-active-slot st) ack ack (if (list? pids) pids '())
      (list (length (full-rt-worker-ctx-prefix-pf-toks st)) (length (full-rt-worker-ctx-mt-pf-toks st)))
      saved-toks total-toks evp? 16 rt-opt: rt turns-str: turns-str think?: think?)))

;; Return active slot's persistent TraceJitWaveBridge, rebuilding fail-closed on scope mismatch.
(def (full-rt-worker-ensure-trace-jit-locked! (st : full-rt-worker-ctx))
  (let* ((rt (full-rt-worker-ctx-rt st)) (slot (full-rt-worker-ctx-active-slot st))
         (voc (if rt (:- (model-session-vocab-size rt) :fixnum) 0)) (cur (full-rt-worker-ctx-trace-jit st)))
    (if (not rt) (begin (full-rt-worker-invalidate-trace-jit-locked! st) #f)
      (if (and (trace-jit-wave-bridge? cur)
               (trace-jit-slot-scope-valid? (full-rt-worker-ctx-trace-jit-slot st) slot
                                            (full-rt-worker-ctx-trace-jit-vocab st) voc))
        cur
        (let ((br (create-trace-jit-wave-bridge prog-opt: (model-session-graph rt) promote-hits: 1)))
          (trace-jit-bridge-set-eos-ids! br (model-session-eos-ids rt))
          (set! (full-rt-worker-ctx-trace-jit st) br)
          (set! (full-rt-worker-ctx-trace-jit-slot st) slot)
          (set! (full-rt-worker-ctx-trace-jit-vocab st) voc) br)))))

;; Cancel active background PTE-wiring worker and join it before session close/swap.
(def (full-rt-worker-cancel-and-drain-prefetch-locked! (st : full-rt-worker-ctx)) => :boolean
  (weight-wiring-cancel-and-drain! (full-rt-worker-ctx-wiring st)))

;; Off-lock generation-guarded resumable MAP_SHARED MADV_WILLNEED PTE pre-wiring.
(def (full-rt-worker-spawn-weight-wiring-locked!
       (st : full-rt-worker-ctx) (gguf : :string) active-turns-fn avail-ram-fn (floor-mb : :fixnum := 8192)
       (swap-pressure-fn (lambda () (values 0 0)))) => :boolean
  (let ((prog (and (full-rt-worker-ctx-rt st) (model-session-graph (full-rt-worker-ctx-rt st)))))
    (weight-wiring-start! (full-rt-worker-ctx-wiring st) prog gguf active-turns-fn avail-ram-fn floor-mb swap-pressure-fn)))

;; Resume paused PTE wiring quiescently from the saved cursor when `active-turns == 0`.
(def (full-rt-worker-resume-weight-wiring-locked!
       (st : full-rt-worker-ctx) active-turns-fn avail-ram-fn (floor-mb : :fixnum := 8192)
       (swap-pressure-fn (lambda () (values 0 0)))) => :boolean
  (let ((prog (and (full-rt-worker-ctx-rt st) (model-session-graph (full-rt-worker-ctx-rt st)))))
    (weight-wiring-resume! (full-rt-worker-ctx-wiring st) prog active-turns-fn avail-ram-fn floor-mb swap-pressure-fn)))

(def (full-rt-worker-wiring-stats (st : full-rt-worker-ctx))
  (weight-wiring-stats (full-rt-worker-ctx-wiring st)))

;; Quiescent deferred weight-arena + megakernel + certified Super32 + MoE holographic upgrade.
(def (full-rt-worker-upgrade-arena-locked!
       (st : full-rt-worker-ctx) (active-turns : :fixnum) (avail-ram-mb : :fixnum) (floor-ram-mb : :fixnum := 8192)
       (swap-used-mb : :fixnum := 0) (pressure-level : :fixnum := 0) (skip-cs32? : :boolean := #f)
       (skip-prewarm? : :boolean := #f)) => :boolean
  (let ((rt (full-rt-worker-ctx-rt st)) (c4 (full-rt-worker-ctx-c4-stack st)))
    (if (and rt (c4-rewriter-stack? c4))
      (let* ((prog (model-session-graph rt))
             (tenc (make-metal-tape-encoder prog))
             (pool (slot-natural-fork-ensure-pool! (full-rt-worker-ctx-mimo-gdn-pool st)))
             (up?  (rewriter-stack-upgrade-deferred-arena!
                     c4 prog tenc active-turns avail-ram-mb floor-ram-mb
                     allow-sync-pack?: #t swap-used-mb: swap-used-mb pressure-level: pressure-level
                     skip-certified-super32?: skip-cs32?)))
        (set! (full-rt-worker-ctx-mimo-gdn-pool st) pool)
        (let ((prn? (slot-natural-fork-enable-pruner-quiescent! (full-rt-worker-ctx-actuator st) active-turns avail-ram-mb floor-ram-mb)))
          (unless skip-prewarm?
            (slot-prewarm-after-upgrade! prog tenc c4 up? gdn-pool-opt: pool pruner-enabled?: prn?))) up?)
      #f)))
