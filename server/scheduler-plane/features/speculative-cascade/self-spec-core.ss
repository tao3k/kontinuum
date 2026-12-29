;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Core Single-Request Self-Speculation, Dynamic-Depth Effect Handlers & Metrics
;;; (`server/scheduler-plane/features/speculative-cascade/self-spec-core.ss`, split from `server/scheduler-plane/features/speculative-cascade/self-spec.ss`).

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/server/wire/spec-pipeline
        :tao3k/kontinuum/runtime/residency/wave-horizon-governor
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/runtime/residency/features/spec-tree-actors/actors
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/draft-provider
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        :tao3k/kontinuum/runtime/residency/features/layer-stream-coherency/layer-slice-continuation)

(export proto:/kontinuum-spec-actor
        (struct-out spec-actor-ctx)
        create-spec-actor-ctx
        configure-self-spec!
        self-spec-mode
        self-spec-enabled?
        self-spec-window
        set-self-spec-window-cap!
        self-spec-margin
        self-spec-prob
        record-dynamic-depth-stats!
        compute-solo-lineage-cap
        self-spec-target-passes
        self-spec-active-for-req?
        make-default-spec-effect-handlers
        commit-self-spec-tokens!
        record-coalesced-self-spec-wave!
        record-coalesced-t1-draft-step!
        record-multi-actor-fanout!
        record-lineage-zero-ms-hit!
        record-self-spec-req-stats!
        %propose-lineage-into-ctx!
        %default-spec-ctx
        %ss-coda-amortizations
        %ss-coda-amortized-rows
        %ss-multi-actor-batches
        %ss-multi-actor-proposals
        %ss-pool-size-box
        run-self-spec-step-with-ctx!
        run-self-spec-step!
        reset-self-spec-metrics!
        self-spec-health-payload
        self-spec-metrics)

(def proto:/kontinuum-spec-actor "/tao3k/kontinuum/spec-actor/v1")

;; Tear-free immutable self-speculation configuration published atomically via CAS.
(defstruct self-spec-config
  ((mode          : :string)
   (margin        : :flonum)
   (prob          : :flonum)
   (window        : :fixnum)
   (target-passes : :fixnum))
  final: #t)

(def %self-spec-cfg-ab
  (make-atomic-box (self-spec-config "off" 1.5 0.70 1 3)))

(def (%self-spec-cfg-ref) => self-spec-config
  (:- (atomic-box-ref %self-spec-cfg-ab (memory-order acquire))
      self-spec-config))

(def %ss-waves               (make-atomic-fxbox 0))
(def %ss-drafted             (make-atomic-fxbox 0))
(def %ss-accepted            (make-atomic-fxbox 0))
(def %ss-emitted             (make-atomic-fxbox 0))
(def %dd-t1-toks             (make-atomic-fxbox 0))
(def %dd-t3-toks             (make-atomic-fxbox 0))
(def %dd-escalations         (make-atomic-fxbox 0))
(def %ss-actor-waves         (make-atomic-fxbox 0))
(def %ss-actor-yields        (make-atomic-fxbox 0))
(def %ss-coda-amortizations      (make-atomic-fxbox 0))
(def %ss-coda-amortized-rows     (make-atomic-fxbox 0))
(def %ss-lineage-zero-ms-waves   (make-atomic-fxbox 0))
(def %ss-lineage-zero-ms-drafts  (make-atomic-fxbox 0))
(def %ss-multi-actor-batches     (make-atomic-fxbox 0))
(def %ss-multi-actor-proposals   (make-atomic-fxbox 0))
(def %ss-coalesced-waves         (make-atomic-fxbox 0))
(def %ss-coalesced-rows          (make-atomic-fxbox 0))
(def %ss-coalesced-t1-steps      (make-atomic-fxbox 0))
(def %ss-next-actor-id           (make-fx-counter 1))

;; Supervised Actor-Fanout `:std/actor` worker pool for concurrent multi-request fan-out.
(def %ss-pool-size-box (make-atomic-fxbox 0))

;;; Per-actor / per-actor isolated scratch context (ZERO shared mutable buffers!).
(defstruct spec-actor-ctx
  ((actor-id           : :fixnum)
   pf-buf
   acc-buf
   dr-u32
   dd-meta-u32
   dd-mg-f32
   waves
   yields
   coda-amortizations)
  final: #t
  id: tao3k/kontinuum#spec-actor-ctx)

(def (create-spec-actor-ctx (actor-id : :fixnum := -1)) => spec-actor-ctx
  (let ((aid (if (fx>= actor-id 0)
               actor-id
               (fx-counter-add! %ss-next-actor-id 1))))
    (spec-actor-ctx
      aid
      (make-s32vector 16 0)
      (make-s32vector 18 0)
      (make-u32vector 1 0)
      (make-u32vector 2 0)
      (make-f32vector 1 0.0)
      (make-fx-counter 0)
      (make-fx-counter 0)
      (make-fx-counter 0))))

;; Default main-scheduler isolated context (used only by single-threaded
;; `run-self-spec-step!` callers; parallel actors always own their own ctx).
(def %default-spec-ctx (create-spec-actor-ctx 0))

(def (compute-solo-lineage-cap (is-ssm? : :boolean)
                               (budget-mb : :fixnum)
                               (max-batch : :fixnum)
                               (pressure-level : :fixnum := 0))
  => :fixnum
  (if (fx>= pressure-level 2)
    0
    (let ((eff-b (wave-horizon-ssm-row-cap is-ssm? budget-mb max-batch pressure-level 16)))
      (fxmin 15 (fx- eff-b 1)))))

(def (reset-self-spec-metrics!) => :void
  (atomic-fxbox-set! %ss-waves 0 (memory-order release))
  (atomic-fxbox-set! %ss-drafted 0 (memory-order release))
  (atomic-fxbox-set! %ss-accepted 0 (memory-order release))
  (atomic-fxbox-set! %ss-emitted 0 (memory-order release))
  (atomic-fxbox-set! %dd-t1-toks 0 (memory-order release))
  (atomic-fxbox-set! %dd-t3-toks 0 (memory-order release))
  (atomic-fxbox-set! %dd-escalations 0 (memory-order release))
  (atomic-fxbox-set! %ss-actor-waves 0 (memory-order release))
  (atomic-fxbox-set! %ss-actor-yields 0 (memory-order release))
  (atomic-fxbox-set! %ss-coda-amortizations 0 (memory-order release))
  (atomic-fxbox-set! %ss-coda-amortized-rows 0 (memory-order release))
  (atomic-fxbox-set! %ss-lineage-zero-ms-waves 0 (memory-order release))
  (atomic-fxbox-set! %ss-lineage-zero-ms-drafts 0 (memory-order release))
  (atomic-fxbox-set! %ss-multi-actor-batches 0 (memory-order release))
  (atomic-fxbox-set! %ss-multi-actor-proposals 0 (memory-order release))
  (atomic-fxbox-set! %ss-coalesced-waves 0 (memory-order release))
  (atomic-fxbox-set! %ss-coalesced-rows 0 (memory-order release))
  (atomic-fxbox-set! %ss-coalesced-t1-steps 0 (memory-order release))
  (void))

(def (self-spec-window) => :fixnum
  (:- (self-spec-config-window (%self-spec-cfg-ref)) :fixnum))

(def (set-self-spec-window-cap! (win : :fixnum)) => :fixnum
  (let ((clamped (fxmax 1 (fxmin 15 win))))
    (let cas-loop ()
      (let* ((cur (%self-spec-cfg-ref))
             (nxt (using (c cur :- self-spec-config)
                    (self-spec-config c.mode c.margin c.prob clamped c.target-passes)))
             (prev (atomic-box-compare-and-swap!
                     %self-spec-cfg-ab cur nxt (memory-order acquire-release))))
        (unless (eq? prev cur)
          (cas-loop))))
    clamped))

(def (self-spec-margin) => :flonum
  (:- (self-spec-config-margin (%self-spec-cfg-ref)) :flonum))

(def (self-spec-prob) => :flonum
  (:- (self-spec-config-prob (%self-spec-cfg-ref)) :flonum))

(def (self-spec-target-passes) => :fixnum
  (:- (self-spec-config-target-passes (%self-spec-cfg-ref)) :fixnum))

(def (record-dynamic-depth-stats! (n-t1 : :fixnum) (n-t3 : :fixnum) (n-esc : :fixnum)) => :void
  (let ((tot (fx+ n-t1 n-t3)))
    (when (fx> tot 0)
      (atomic-fxbox-fetch-add! %ss-waves 1 (memory-order relaxed))
      (atomic-fxbox-fetch-add! %ss-actor-waves 1 (memory-order relaxed))
      (atomic-fxbox-fetch-add! %ss-emitted tot (memory-order relaxed)))
    (when (fx> n-t1 0)
      (atomic-fxbox-fetch-add! %dd-t1-toks n-t1 (memory-order relaxed)))
    (when (fx> n-t3 0)
      (atomic-fxbox-fetch-add! %dd-t3-toks n-t3 (memory-order relaxed)))
    (when (fx> n-esc 0)
      (atomic-fxbox-fetch-add! %dd-escalations n-esc (memory-order relaxed))))
  (void))

(def (record-coalesced-self-spec-wave! (rows : :fixnum)) => :void
  (atomic-fxbox-fetch-add! %ss-coalesced-waves 1 (memory-order relaxed))
  (atomic-fxbox-fetch-add! %ss-coalesced-rows rows (memory-order relaxed))
  (void))

(def (record-coalesced-t1-draft-step!) => :void
  (atomic-fxbox-fetch-add! %ss-coalesced-t1-steps 1 (memory-order relaxed))
  (void))

(def (record-multi-actor-fanout! (proposals : :fixnum)) => :void
  (atomic-fxbox-fetch-add! %ss-multi-actor-batches 1 (memory-order relaxed))
  (when (fx> proposals 0)
    (atomic-fxbox-fetch-add! %ss-multi-actor-proposals proposals (memory-order relaxed)))
  (void))

(def (record-lineage-zero-ms-hit! (drafts : :fixnum)) => :void
  (when (fx> drafts 0)
    (atomic-fxbox-fetch-add! %ss-lineage-zero-ms-waves 1 (memory-order relaxed))
    (atomic-fxbox-fetch-add! %ss-lineage-zero-ms-drafts drafts (memory-order relaxed)))
  (void))

(def (record-self-spec-req-stats! (st : server-state) (dr : :fixnum) (hits : :fixnum) (acc : :fixnum)) => :void
  (using (s st :- server-state)
    (atomic-fxbox-fetch-add! %ss-waves 1 (memory-order relaxed))
    (atomic-fxbox-fetch-add! %ss-actor-waves 1 (memory-order relaxed))
    (atomic-fxbox-fetch-add! %ss-drafted dr (memory-order relaxed))
    (atomic-fxbox-fetch-add! %ss-accepted hits (memory-order relaxed))
    (atomic-fxbox-fetch-add! %ss-emitted acc (memory-order relaxed))
    (atomic-fxbox-fetch-add! s.spec-passes-t 1 (memory-order relaxed))
    (atomic-fxbox-fetch-add! s.spec-drafted-t dr (memory-order relaxed))
    (atomic-fxbox-fetch-add! s.spec-accepted-t hits (memory-order relaxed)))
  (void))

(def (configure-self-spec! (mode : :string) (margin : :flonum) (prob : :flonum)
                           (window : :fixnum) (target-passes : :fixnum))
  => :void
  (atomic-box-set!
    %self-spec-cfg-ab
    (self-spec-config mode margin prob
                      (fxmax 1 (fxmin 8 window))
                      (fxmax 1 target-passes))
    (memory-order release))
  (void))

(def (self-spec-mode)
  => :string
  (:- (self-spec-config-mode (%self-spec-cfg-ref)) :string))

(def (self-spec-enabled?)
  => :boolean
  (let ((m (self-spec-mode)))
    (or (string=? m "looped")
        (string=? m "dynamic")
        (string=? m "tree"))))

(def (self-spec-active-for-req? (st : server-state) (req : gen-req))
  => :boolean
  (let ((m (self-spec-mode)))
    (and (or (string=? m "looped")
             (string=? m "dynamic")
             (string=? m "tree"))
         (using ((s st :- server-state)
                 (r req :- gen-req))
           (and (fx>= r.prefill-pos r.plen)
                (not r.contract)
                (not r.dfa)
                (not r.bitset)
                (not (req-needs-host-sampler? r))
                (null? r.stop-seqs)
                (or (string=? m "tree")
                    (fx> (c-kont-model-loop-max-passes s.model) 1)))))))

(def (%propose-lineage-into-ctx! (req : gen-req) (max-w : :fixnum) (ctx : spec-actor-ctx))
  => :fixnum
  (if (fx<= max-w 0)
    0
    (using (c ctx :- spec-actor-ctx)
      (let-values (((hbuf hlen) (get-req-history-s32! req)))
        (let* ((lp   (ensure-lineage-pool!))
               (lkey (req-lineage-key req))
               (n    (lineage-pool-propose-ngram!
                       lp lkey hbuf hlen max-w 2 c.pf-buf)))
          (if (fx> n 0) n 0))))))

(def (commit-self-spec-tokens! (st : server-state) (req : gen-req)
                               (ctx : spec-actor-ctx)
                               (n-toks : :fixnum) (eos : :fixnum))
  => :symbol
  (using ((s st :- server-state)
          (r req :- gen-req)
          (c ctx :- spec-actor-ctx))
    (let lp ((i 0 :- :fixnum))
      => :symbol
      (if (fx>= i n-toks)
        'continue
        (let ((nt (s32vector-ref c.acc-buf i)))
          (if (fx= nt eos)
            'stop
            (begin
              (set! r.gen-ids (cons nt r.gen-ids))
              (set! r.last-tok nt)
              (set! r.decode-step (fx+ r.decode-step 1))
              (when r.stream?
                (fanout-post-emit-token! s r nt))
              (if (fx>= r.decode-step r.max-tokens)
                'length
                (lp (fx+ i 1))))))))))

;;; Build the canonical SRFI-226 algebraic effect handler table for speculative
;;; & dynamic-depth waves:
;;;   - `'spec-lineage-propose`: runs Lineage n-gram proposal into per-actor `ctx.pf-buf`.
;;;   - `'spec-coda-prefetch`:   dispatches Lane B `F_RDADVISE` lookahead on cold Coda.
;;;   - `'spec-coda-evict`:      dispatches Lane B `MADV_DONTNEED` after wave retirement.
;;;   - `'spec-slice-yield`:     awaits optional prefetch completion & runs `on-yield-fn`.
(def (%build-spec-effect-handlers (on-yield-fn : :procedure))
  (make-effect-handler-table
    (cons 'spec-lineage-propose
          (actor-exec-tail-handler
            (lambda (payload)
              (%propose-lineage-into-ctx!
                (:- (vector-ref payload 0) gen-req)
                (:- (vector-ref payload 1) :fixnum)
                (:- (vector-ref payload 2) spec-actor-ctx)))))
    (cons 'spec-coda-prefetch
          (actor-exec-tail-handler
            (lambda (payload)
              (submit-cold-layer-prefetch!
                (vector-ref payload 0)
                (:- (vector-ref payload 1) :fixnum)
                (:- (vector-ref payload 2) :fixnum)))))
    (cons 'spec-coda-evict
          (actor-exec-tail-handler
            (lambda (payload)
              (let ((comp (submit-cold-layer-evict!
                            (vector-ref payload 0)
                            (:- (vector-ref payload 1) :fixnum)
                            (:- (vector-ref payload 2) :fixnum))))
                (when (Completion? comp)
                  (completion-wait! comp))
                'evicted))))
    (cons 'spec-slice-yield
          (actor-exec-tail-handler
            (lambda (payload)
              (atomic-fxbox-fetch-add! %ss-actor-yields 1 (memory-order relaxed))
              (on-yield-fn payload)
              'resumed)))))

(def %default-spec-effect-table (%build-spec-effect-handlers void))

(def (make-default-spec-effect-handlers (on-yield-fn : :procedure := void))
  (if (eq? on-yield-fn void)
    %default-spec-effect-table
    (%build-spec-effect-handlers on-yield-fn)))

;;; Execute one self-speculation or dynamic-depth wave using ONLY the isolated
;;; `ctx : spec-actor-ctx` and declarative SRFI-226 algebraic effects.
(def (run-self-spec-step-with-ctx! (st : server-state)
                                   (req : gen-req)
                                   (eos : :fixnum)
                                   (ctx : spec-actor-ctx)
                                   (pre-pf-len : :fixnum := -1)
                                   (pre-pf-buf #f)
                                   (manage-coda? : :boolean := #t))
  => :symbol
  (using ((s st :- server-state)
          (r req :- gen-req)
          (c ctx :- spec-actor-ctx))
    (let* ((cur-pos  (fx+ r.plen r.decode-step -1))
           (rem-room (fxmax 0 (fx- s.max-seq-len cur-pos 1)))
           (rem-gen  (fxmax 0 (fx- r.max-tokens r.decode-step 1)))
           (rem-cap  (fxmin rem-room rem-gen))
           (det      s.deterministic-gemm)
           (n-layers (c-kont-model-n-layers s.model))
           (cuts     (if manage-coda? (active-layer-slice-cuts s.model s.engine) '()))
           (has-coda? (and manage-coda? (pair? cuts) (fx> (:- (car cuts) :fixnum) 0)
                           (fx< (:- (car cuts) :fixnum) n-layers)))
           (coda-lo  (if has-coda? (:- (car cuts) :fixnum) 0)))
      (let ((cfg (%self-spec-cfg-ref)))
        (using (sc cfg :- self-spec-config)
          (cond
           ((req-cancelled-now? r) 'cancelled)
           ((and r.deadline-ms (>= (now-ms) r.deadline-ms)) 'timeout)
           ((or (fx>= cur-pos s.max-seq-len) (not r.seq)) 'length)
           ((string=? sc.mode "tree")
            ;; 54.02 Shannon Predictive Entropy Law: Pluggable `DraftProvider` chain
            ;; (`SymbolicDFA` -> `LineageSuffix` -> endogenous drafter/`MTPHead` -> `B*=1 root-only`)
            ;; with exact draft accounting (BUG E fix).
            (let ((max-w (fxmin 7 (fxmax 0 (fxmin sc.window rem-cap)))))
          (let-values (((f nb exact-dr prov-id)
                        (draft-provider-propose-frontier! st req cur-pos max-w eos det 3)))
            (let* ((max-d (spec-tree-finalize! f))
                   (_ (try-perform! 'spec-tree-ready (cons nb max-d) (lambda () #f)))
                   (pf-comp (if has-coda?
                              (try-perform! 'spec-coda-prefetch (vector s.engine coda-lo n-layers)
                                            (lambda () (submit-cold-layer-prefetch! s.engine coda-lo n-layers)))
                              #f))
                   (_ (begin
                        (fx-counter-add! c.yields 1)
                        (try-perform! 'spec-slice-yield
                                      (vector c.actor-id 'tree-pre-verify cur-pos exact-dr pf-comp)
                                      (lambda () 'inline))))
                   (t0 (now-s)))
              (let-values (((acc _win _lin)
                            (spec-tree-verify-frontier! s.engine s.bctx r.seq cur-pos f det c.acc-buf)))
                (let ((ms (* (- (now-s) t0) 1000.0)))
                  (when (Completion? pf-comp) (completion-wait! pf-comp))
                  (when has-coda?
                    (try-perform! 'spec-coda-evict (vector s.engine coda-lo n-layers)
                                  (lambda ()
                                    (let ((ev (submit-cold-layer-evict! s.engine coda-lo n-layers)))
                                      (when (Completion? ev) (completion-wait! ev))
                                      'evicted))))
                  (set! r.spec-verify-ms (+ r.spec-verify-ms ms))
                  (if (fx< acc 1)
                    'oom
                    (let ((hits (fxmax 0 (fx- acc 1))))
                      ;; BUG E fix: record exact proposed draft node count (`0` on root-only).
                      (record-self-spec-req-stats! st exact-dr hits acc)
                      (let ((res (commit-self-spec-tokens! st req ctx acc eos)))
                        (when (fx>= acc 2) (publish-recent-verified-slice! r (fx+ acc 2)))
                        (when (eq? res 'continue) (maybe-publish-stream-chunk! r))
                        res)))))))))
       ((string=? sc.mode "dynamic")
        (let* ((win (fxmin sc.window (fxmax 1 (fx+ rem-cap 1))))
               (pf-comp
                (if has-coda?
                  (try-perform! 'spec-coda-prefetch (vector s.engine coda-lo n-layers)
                                (lambda () (submit-cold-layer-prefetch! s.engine coda-lo n-layers)))
                  #f))
               (_ (begin
                    (fx-counter-add! c.yields 1)
                    (try-perform! 'spec-slice-yield
                                  (vector c.actor-id 'dynamic-pre cur-pos win pf-comp)
                                  (lambda () 'inline))))
               (t0 (now-s))
               (dn (engine-dynamic-depth-s32!
                     s.engine s.bctx r.seq cur-pos r.last-tok
                     sc.target-passes win sc.margin sc.prob
                     det c.acc-buf c.dd-meta-u32 c.dd-mg-f32))
               (ms (* (- (now-s) t0) 1000.0)))
          (when (Completion? pf-comp)
            (completion-wait! pf-comp))
          (when has-coda?
            (fx-counter-add! c.coda-amortizations 1)
            (atomic-fxbox-fetch-add! %ss-coda-amortizations 1 (memory-order relaxed))
            (atomic-fxbox-fetch-add! %ss-coda-amortized-rows (fxmax 1 dn) (memory-order relaxed))
            (try-perform! 'spec-coda-evict (vector s.engine coda-lo n-layers)
                          (lambda ()
                            (let ((ev (submit-cold-layer-evict! s.engine coda-lo n-layers)))
                              (when (Completion? ev) (completion-wait! ev))
                              'evicted))))
          (set! r.decode-ms (+ r.decode-ms ms))
          (if (fx< dn 1)
            'oom
            (let ((esc (u32vector-ref c.dd-meta-u32 1)))
              (fx-counter-add! c.waves 1)
              (atomic-fxbox-fetch-add! %ss-waves 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! %ss-actor-waves 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! %ss-emitted dn (memory-order relaxed))
              (if (fx> esc 0)
                (begin
                  (atomic-fxbox-fetch-add! %dd-escalations 1 (memory-order relaxed))
                  (atomic-fxbox-fetch-add! %dd-t3-toks dn (memory-order relaxed)))
                (atomic-fxbox-fetch-add! %dd-t1-toks dn (memory-order relaxed)))
              (let ((res (commit-self-spec-tokens! st req ctx dn eos)))
                (when (eq? res 'continue)
                  (maybe-publish-stream-chunk! r))
                res)))))
       (else
        ;; Mode "looped": Hybrid Lineage n-gram + lossless T=1 -> T=target self-speculation
        ;; with Stage XVIII-1 / XIX 0-ms Lineage AMX tile-filling escalation (`W -> 11` for
        ;; `B=12` under <=4.5 GB, `W -> 15` for `B=16` full `16x32` CLUT AMX on >=5.0 GB /
        ;; unbounded; cold `T=1` drafts strictly remain at `sc.window`).
        (let*-values (((_rwg-admit? rwg-lvl _vcap) (residency-wave-guard-horizon-state)))
          (let* ((max-w (if (fx>= rwg-lvl 2) 0 (fxmin (fxmax 1 sc.window) rem-cap)))
                 (is-ssm? (fx= (c-kont-model-state-kind s.model) 2))
                 (solo-cap (compute-solo-lineage-cap is-ssm? (memory-governor-budget-mb) s.max-batch rwg-lvl))
                 (lin-w (fxmin solo-cap rem-cap))
               (pf-len
                (cond
                 ((fx>= pre-pf-len 0)
                  (let ((clamped (fxmin pre-pf-len lin-w)))
                    (when (and pre-pf-buf (fx> clamped 0))
                      (let cp ((i 0))
                        (when (fx< i clamped)
                          (s32vector-set! c.pf-buf i (s32vector-ref pre-pf-buf i))
                          (cp (fx+ i 1)))))
                    clamped))
                 ((fx> lin-w 0)
                  (:- (try-perform! 'spec-lineage-propose (vector req lin-w ctx)
                                    (lambda () (%propose-lineage-into-ctx! req lin-w ctx)))
                      :fixnum))
                 (else 0)))
               (eff-draft-w (if (fx> pf-len 0)
                              (fxmin solo-cap (fxmax max-w pf-len))
                              (fxmin 7 max-w)))
               (_ (when (fx> pf-len 0)
                    (atomic-fxbox-fetch-add! %ss-lineage-zero-ms-waves 1 (memory-order relaxed))
                    (atomic-fxbox-fetch-add! %ss-lineage-zero-ms-drafts pf-len (memory-order relaxed))))
               (pf-comp
                (if has-coda?
                  (try-perform! 'spec-coda-prefetch (vector s.engine coda-lo n-layers)
                                (lambda () (submit-cold-layer-prefetch! s.engine coda-lo n-layers)))
                  #f))
               (_ (begin
                    (fx-counter-add! c.yields 1)
                    (try-perform! 'spec-slice-yield
                                  (vector c.actor-id 'looped-pre-verify cur-pos eff-draft-w pf-comp)
                                  (lambda () 'inline))))
               (t0 (now-s))
               (acc (engine-looped-self-spec-s32!
                      s.engine s.bctx r.seq cur-pos r.last-tok
                      1 eff-draft-w sc.margin
                      c.pf-buf pf-len det c.acc-buf c.dr-u32))
               (ms (* (- (now-s) t0) 1000.0)))
          (when (Completion? pf-comp)
            (completion-wait! pf-comp))
          (when has-coda?
            (let ((amort-rows (fx+ 1 eff-draft-w)))
              (fx-counter-add! c.coda-amortizations 1)
              (atomic-fxbox-fetch-add! %ss-coda-amortizations 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! %ss-coda-amortized-rows amort-rows (memory-order relaxed))
              (try-perform! 'spec-coda-evict (vector s.engine coda-lo n-layers)
                            (lambda ()
                              (let ((ev (submit-cold-layer-evict! s.engine coda-lo n-layers)))
                                (when (Completion? ev) (completion-wait! ev))
                                'evicted)))))
          (set! r.spec-verify-ms (+ r.spec-verify-ms ms))
          (if (fx< acc 1)
            'oom
            (let ((dr   (u32vector-ref c.dr-u32 0))
                  (hits (fxmax 0 (fx- acc 1))))
              (fx-counter-add! c.waves 1)
              (atomic-fxbox-fetch-add! %ss-waves 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! %ss-actor-waves 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! %ss-drafted dr (memory-order relaxed))
              (atomic-fxbox-fetch-add! %ss-accepted hits (memory-order relaxed))
              (atomic-fxbox-fetch-add! %ss-emitted acc (memory-order relaxed))
              (atomic-fxbox-fetch-add! s.spec-passes-t 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! s.spec-drafted-t dr (memory-order relaxed))
              (atomic-fxbox-fetch-add! s.spec-accepted-t hits (memory-order relaxed))
              (let ((res (commit-self-spec-tokens! st req ctx acc eos))
                    (full-replay? (and (fx> pf-len 0) (fx= hits pf-len))))
                ;; Avoid polluting the Lineage bigram ring with redundant short `-1`-delimited
                ;; fragments on 100%-accepted warm replay waves (full trajectory already cached).
                (unless full-replay?
                  (when (fx<= r.decode-step (fxmax 8 acc))
                    (publish-prompt-gen-seam! r (fxmax 8 acc)))
                  (when (fx>= acc 2)
                    (publish-recent-verified-slice! r (fx+ acc 2)))
                  (when (eq? res 'continue)
                    (maybe-publish-stream-chunk! r)))
                res))))))))))))

(def (run-self-spec-step! (st : server-state) (req : gen-req) (eos : :fixnum))
  => :symbol
  (if (effect-handler-installed? 'spec-slice-yield)
    (run-self-spec-step-with-ctx! st req eos %default-spec-ctx)
    (:- (actor-exec-with-tail-effect-handlers
          (make-default-spec-effect-handlers)
          (lambda () (run-self-spec-step-with-ctx! st req eos %default-spec-ctx))
          'kont-self-spec-effect)
        :symbol)))


(def (self-spec-health-payload model)
  (using (sc (%self-spec-cfg-ref) :- self-spec-config)
    (hash ("mode" sc.mode)
          ("has_mtp_head" (and model (= (model-has-mtp-head model) 1)))
          ("loop_passes" (if model (c-kont-model-loop-passes model) 1))
          ("loop_max_passes" (if model (c-kont-model-loop-max-passes model) 1))
          ("margin_thresh" sc.margin)
          ("prob_thresh" sc.prob)
          ("window" sc.window)
          ("actor_isolated_ctx" #t))))

(def (self-spec-metrics)
  (hash ("mode" (self-spec-mode))
        ("waves" (atomic-fxbox-ref %ss-waves (memory-order acquire)))
        ("actor_waves" (atomic-fxbox-ref %ss-actor-waves (memory-order acquire)))
        ("actor_yields" (atomic-fxbox-ref %ss-actor-yields (memory-order acquire)))
        ("coda_amortizations" (atomic-fxbox-ref %ss-coda-amortizations (memory-order acquire)))
        ("coda_amortized_rows" (atomic-fxbox-ref %ss-coda-amortized-rows (memory-order acquire)))
        ("lineage_zero_ms_waves" (atomic-fxbox-ref %ss-lineage-zero-ms-waves (memory-order acquire)))
        ("lineage_zero_ms_drafts" (atomic-fxbox-ref %ss-lineage-zero-ms-drafts (memory-order acquire)))
        ("multi_actor_batches" (atomic-fxbox-ref %ss-multi-actor-batches (memory-order acquire)))
        ("multi_actor_proposals" (atomic-fxbox-ref %ss-multi-actor-proposals (memory-order acquire)))
        ("coalesced_multi_actor_waves" (atomic-fxbox-ref %ss-coalesced-waves (memory-order acquire)))
        ("coalesced_multi_actor_rows" (atomic-fxbox-ref %ss-coalesced-rows (memory-order acquire)))
        ("coalesced_t1_draft_steps" (atomic-fxbox-ref %ss-coalesced-t1-steps (memory-order acquire)))
        ("actor_pool_size" (atomic-fxbox-ref %ss-pool-size-box (memory-order acquire)))
        ("drafted_tokens" (atomic-fxbox-ref %ss-drafted (memory-order acquire)))
        ("accepted_tokens" (atomic-fxbox-ref %ss-accepted (memory-order acquire)))
        ("emitted_tokens" (atomic-fxbox-ref %ss-emitted (memory-order acquire)))
        ("dynamic_t1_tokens" (atomic-fxbox-ref %dd-t1-toks (memory-order acquire)))
        ("dynamic_t3_tokens" (atomic-fxbox-ref %dd-t3-toks (memory-order acquire)))
        ("dynamic_escalations" (atomic-fxbox-ref %dd-escalations (memory-order acquire)))))
