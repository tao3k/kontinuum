;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Hexagonal Runtime Feature for ADR-0119:
;;;   Live Streaming Pressure-Resumable Byte-Governed Dual-Substrate Silicon Fabric
;;;   (`Runtime.emmu +streaming-silicon-fabric`).
;;;
;;; Strictly ZERO sibling static imports outside `runtime/emmu-kv/*`, ZERO server
;;; imports, ZERO hardcoded model names, ZERO env-var reads.

(import (only-in :clan/poo/object .o force-object)
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
        :tao3k/kontinuum/runtime/emmu-kv/escape-residency-wave
        "streaming-silicon-planner.ss"
        :std/sync/atomic)

(export +ssf-cap-all+ +ssf-default-static-cap-bytes+ +ssf-default-headroom-bps+
        +ssf-default-min-reserve-bytes+ +ssf-default-fallback-bytes+
        +ssf-default-max-sessions+ +ssf-max-chunk-tokens+ +ssf-max-total-tokens+
        (struct-out StreamingSiliconSession)
        StreamingSiliconFabricRegistry StreamingSiliconFabricRegistry?
        streaming-silicon-fabric-caps emmu-has-streaming-silicon-fabric?
        estimate-dual-substrate-slot-bytes plan-streaming-segment-start
        plan-streaming-segment-resume make-streaming-silicon-fabric-registry
        encode-streaming-fabric-sse-frame start-streaming-silicon-wave!
        resume-streaming-silicon-wave! reap-streaming-silicon-sessions!
        streaming-silicon-fabric-telemetry
        StreamingSiliconFabric. streaming-silicon-fabric-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct StreamingSiliconSession
  (session-id tenant-domain state created-ms ttl-ms committed-seq total-tokens
   chunk-tokens audit-exact? auto-tier-requested? geom-alist escape-alist
   last-firewall-quarantined?)
  final: #t)

(defstruct StreamingSiliconFabricRegistry
  (mu max-sessions static-cap-bytes headroom-bps min-reserve-bytes fallback-bytes
   next-seq sessions parked-count active-bytes idle-bytes streams-started streams-parked
   streams-resumed streams-completed emitted-tokens-total replay-rejected-total
   ahead-rejected-total tenant-rejected-total expired-rejected-total
   quarantine-downgrades-total)
  final: #t)

(def (%with-ssf-lock (reg : StreamingSiliconFabricRegistry) thunk)
  (with-completion-fifo-gate (StreamingSiliconFabricRegistry-mu reg) (thunk)))

(def (make-streaming-silicon-fabric-registry
       max-sessions: (max-sessions +ssf-default-max-sessions+)
       static-cap-bytes: (static-cap +ssf-default-static-cap-bytes+)
       headroom-bps: (headroom-bps +ssf-default-headroom-bps+)
       min-reserve-bytes: (min-reserve +ssf-default-min-reserve-bytes+)
       fallback-bytes: (fallback-bytes +ssf-default-fallback-bytes+))
  (let ((cap (max 1 (min 256 (if (and (integer? max-sessions) (exact? max-sessions))
                                 max-sessions
                                 +ssf-default-max-sessions+)))))
    (make-StreamingSiliconFabricRegistry
      (make-completion-fifo-gate 'streaming-silicon-fabric-registry)
      cap (%ssf-u64-nonneg static-cap) (min 8000 (%ssf-u64-nonneg headroom-bps))
      (%ssf-u64-nonneg min-reserve) (%ssf-u64-nonneg fallback-bytes)
      1 (make-hash-table) 0 0 0 0 0 0 0 0 0 0 0 0 0)))

(def (%count-parked-sessions (reg : StreamingSiliconFabricRegistry))
  (StreamingSiliconFabricRegistry-parked-count reg))

(def (%bump-parked-count! (reg : StreamingSiliconFabricRegistry) (delta : :fixnum))
  (let ((nxt (fx+ (:- (StreamingSiliconFabricRegistry-parked-count reg) :fixnum) delta)))
    (StreamingSiliconFabricRegistry-parked-count-set! reg (if (fx> nxt 0) nxt 0))))

;; Start a new streaming pressure-resumable byte-governed wave over `bank` & `reg`.
;; Returns `(values ok? http-code content-type payload-or-sse-string meta-alist)`.
(def (start-streaming-silicon-wave!
       (bank : DualSiliconBank) (reg : StreamingSiliconFabricRegistry) tenant-domain
       total-tokens: (total-tokens 64) chunk-tokens: (chunk-tokens 16)
       n-layers: (n-layers 16) n-experts: (n-experts 64) hidden-dim: (hidden-dim 512)
       sffn: (sffn 256) shffn: (shffn 256) b-logical: (b-logical 64) top-k: (top-k 4)
       vocab-size: (vocab-size 4096) n-reqs: (n-reqs 4) cand-count: (cand-count 256)
       audit-exact?: (audit-exact? #f) firewall-quarantined?: (fw-q? #f)
       auto-tier-requested?: (auto-tier? #t) override-uma?: (ov-uma? #f)
       override-avail-mib: (ov-avail 16384) override-pressure-level: (ov-press 0)
       override-probe-ok?: (ov-probe-ok? #t) min-avail-floor-mib: (min-floor 4096)
       tier-trigger-avail-mib: (tier-trig 10240) cand-think-elide: (cand-think 160)
       cand-jump-fwd: (cand-jump 48) draft-window: (draft-w 16)
       raw-neural-tok-s: (raw-tps 1000000) ttl-ms: (ttl-ms +rsb-default-ttl-ms+)
       now-ms: (opt-now-ms #f) segment-exec-fn: (seg-exec-fn #f))
  (let* ((now (or opt-now-ms (%ssf-now-ms)))
         (btel (dual-silicon-bank-telemetry bank))
         (idle-now (cdr (assq 'idle-slots btel)))
         (act-now (cdr (assq 'active-slots btel)))
         (slot-bytes (estimate-dual-substrate-slot-bytes
                       n-layers n-experts hidden-dim sffn shffn vocab-size n-reqs cand-count))
         (parked-now (%with-ssf-lock reg (lambda () (%count-parked-sessions reg))))
         (plan (plan-streaming-segment-start
                 tenant-domain
                 total-tokens: total-tokens chunk-tokens: chunk-tokens
                 audit-exact?: audit-exact? firewall-quarantined?: fw-q?
                 override-uma?: ov-uma? override-avail-mib: ov-avail
                 override-pressure-level: ov-press override-probe-ok?: ov-probe-ok?
                 min-avail-floor-mib: min-floor tier-trigger-avail-mib: tier-trig
                 auto-tier-requested?: auto-tier? n-experts: n-experts
                 idle-slots: idle-now parked-count: parked-now
                 max-parked: (StreamingSiliconFabricRegistry-max-sessions reg)
                 active-bytes: (* act-now slot-bytes) idle-bytes: (* idle-now slot-bytes)
                 incoming-bytes: slot-bytes
                 static-cap-bytes: (StreamingSiliconFabricRegistry-static-cap-bytes reg)
                 headroom-bps: (StreamingSiliconFabricRegistry-headroom-bps reg)
                 min-reserve-bytes: (StreamingSiliconFabricRegistry-min-reserve-bytes reg)
                 fallback-bytes: (StreamingSiliconFabricRegistry-fallback-bytes reg)))
         (act (cdr (assq 'segment-action plan)))
         (ev-now (%ssf-evict-for-plan! bank plan))
         (geom (list (cons 'n-layers n-layers) (cons 'n-experts n-experts)
                     (cons 'hidden-dim hidden-dim) (cons 'sffn sffn) (cons 'shffn shffn)
                     (cons 'b-logical b-logical) (cons 'top-k top-k)
                     (cons 'vocab-size vocab-size) (cons 'n-reqs n-reqs)
                     (cons 'cand-count cand-count) (cons 'slot-bytes slot-bytes)))
         (esc-in (list (cons 'cand-think-elide cand-think) (cons 'cand-jump-fwd cand-jump)
                       (cons 'draft-window draft-w) (cons 'raw-neural-tok-s raw-tps))))
    (cond
     ((eq? act 'reject-tenant)
      (%with-ssf-lock reg
        (lambda ()
          (StreamingSiliconFabricRegistry-tenant-rejected-total-set!
            reg (+ (StreamingSiliconFabricRegistry-tenant-rejected-total reg) 1))))
      (values #f 403 "application/json" "forbidden-invalid-tenant-domain" plan))
     ((eq? act 'reject-cursor)
      (values #f 400 "application/json" "invalid-stream-cursor-or-bounds" plan))
     ((eq? act 'reject-capacity)
      (values #f 503 "application/json" "streaming-fabric-registry-full" plan))
     ((eq? act 'park-pressure)
      (let ((sid
             (%with-ssf-lock reg
               (lambda ()
                 (if (>= (%count-parked-sessions reg)
                         (StreamingSiliconFabricRegistry-max-sessions reg))
                   #f
                   (let* ((seq (StreamingSiliconFabricRegistry-next-seq reg))
                          (id (string-append "ssf-" (number->string tenant-domain) "-" (number->string seq)))
                          (sess (make-StreamingSiliconSession
                                  id tenant-domain 'parked now ttl-ms 0 total-tokens chunk-tokens
                                  audit-exact? auto-tier? geom esc-in fw-q?)))
                     (StreamingSiliconFabricRegistry-next-seq-set! reg (+ seq 1))
                     (hash-put! (StreamingSiliconFabricRegistry-sessions reg) id sess)
                     (%bump-parked-count! reg 1)
                     (StreamingSiliconFabricRegistry-streams-started-set!
                       reg (+ (StreamingSiliconFabricRegistry-streams-started reg) 1))
                     (StreamingSiliconFabricRegistry-streams-parked-set!
                       reg (+ (StreamingSiliconFabricRegistry-streams-parked reg) 1))
                     id))))))
        (if (not sid)
          (values #f 503 "application/json" "streaming-fabric-registry-full" plan)
          (values #t 200 "text/event-stream"
                  (%ssf-format-pressure-park-sse sid tenant-domain 0 total-tokens ev-now slot-bytes plan)
                  (append (list (cons 'checkpoint-id sid) (cons 'evicted-idle-slots ev-now)
                                (cons 'pinned-leases 0) (cons 'slot-bytes slot-bytes))
                          plan)))))
     (else
      (let-values (((aok? acode lease-or-err)
                    (dual-silicon-bank-acquire!
                      bank tenant-domain n-layers n-experts hidden-dim sffn shffn
                      b-logical top-k vocab-size n-reqs cand-count)))
        (if (not aok?)
            (values #f acode "application/json" lease-or-err plan)
            (dynamic-wind
              void
              (lambda ()
                (let* ((es (cdr (assq 'emit-start plan)))
                       (ee (cdr (assq 'emit-end plan)))
                       (ec (cdr (assq 'emit-count plan)))
                       (done? (= ee total-tokens))
                       (eff-audit? (cdr (assq 'effective-audit-exact? plan)))
                       (esc (plan-escape-compaction
                              tenant-domain total-tokens cand-think cand-jump
                              #t #t #t #t draft-w audit-exact? fw-q?))
                       (eff-tps (compute-effective-task-tok-s
                                  raw-tps total-tokens (cdr (assq 'residual-tokens esc))))
                       (exec-meta (if (procedure? seg-exec-fn)
                                      (seg-exec-fn lease-or-err es ee eff-audit? fw-q?)
                                      '()))
                       (sid
                        (%with-ssf-lock reg
                          (lambda ()
                            (let* ((seq (StreamingSiliconFabricRegistry-next-seq reg))
                                   (id (string-append "ssf-" (number->string tenant-domain) "-" (number->string seq)))
                                   (st (if done? 'completed 'parked))
                                   (sess (make-StreamingSiliconSession
                                           id tenant-domain st now ttl-ms ee total-tokens chunk-tokens
                                           audit-exact? auto-tier? geom esc-in fw-q?)))
                              (StreamingSiliconFabricRegistry-next-seq-set! reg (+ seq 1))
                              (hash-put! (StreamingSiliconFabricRegistry-sessions reg) id sess)
                              (StreamingSiliconFabricRegistry-streams-started-set!
                                reg (+ (StreamingSiliconFabricRegistry-streams-started reg) 1))
                              (StreamingSiliconFabricRegistry-emitted-tokens-total-set!
                                reg (+ (StreamingSiliconFabricRegistry-emitted-tokens-total reg) ec))
                              (if done?
                                  (StreamingSiliconFabricRegistry-streams-completed-set!
                                    reg (+ (StreamingSiliconFabricRegistry-streams-completed reg) 1))
                                  (begin
                                    (%bump-parked-count! reg 1)
                                    (StreamingSiliconFabricRegistry-streams-parked-set!
                                      reg (+ (StreamingSiliconFabricRegistry-streams-parked reg) 1))))
                              (when (eq? act 'emit-quarantine)
                                (StreamingSiliconFabricRegistry-quarantine-downgrades-total-set!
                                  reg (+ (StreamingSiliconFabricRegistry-quarantine-downgrades-total reg) 1)))
                              id)))))
                  (values #t 200 "text/event-stream"
                          (%ssf-format-emitted-segment-sse
                            sid tenant-domain act plan lease-or-err total-tokens slot-bytes ev-now eff-tps exec-meta)
                          (append (list (cons 'checkpoint-id sid)
                                        (cons 'cache-hit? (DualSiliconLease-cache-hit? lease-or-err))
                                        (cons 'slot-id (DualSiliconLease-slot-id lease-or-err))
                                        (cons 'evicted-idle-slots ev-now)
                                        (cons 'complete? done?)
                                        (cons 'slot-bytes slot-bytes)
                                        (cons 'effective-task-tok-s eff-tps))
                                  plan))))
              (lambda () (dual-silicon-bank-release! bank lease-or-err)))))))))

;; Resume a parked streaming wave by `checkpoint-id`, `tenant-domain`, and exact
;; `resume-cursor` (`Last-Event-ID`). Thread-safe across Actor-Fanout threads.
(def (resume-streaming-silicon-wave!
       (bank : DualSiliconBank)
       (reg : StreamingSiliconFabricRegistry)
       checkpoint-id
       req-tenant
       resume-cursor
       chunk-tokens: (opt-chunk #f)
       live-firewall-quarantined?: (fw-q? #f)
       override-uma?: (ov-uma? #f)
       override-avail-mib: (ov-avail 16384)
       override-pressure-level: (ov-press 0)
       override-probe-ok?: (ov-probe-ok? #t)
       min-avail-floor-mib: (min-floor 4096)
       tier-trigger-avail-mib: (tier-trig 10240)
       now-ms: (opt-now-ms #f)
       segment-exec-fn: (seg-exec-fn #f))
  (let* ((now (or opt-now-ms (%ssf-now-ms)))
         (btel (dual-silicon-bank-telemetry bank))
         (idle-now (cdr (assq 'idle-slots btel)))
         (act-now (cdr (assq 'active-slots btel)))
         (claim
          (%with-ssf-lock reg
            (lambda ()
              (let ((sess (hash-get (StreamingSiliconFabricRegistry-sessions reg) checkpoint-id)))
                (if (not sess)
                    (list 'missing)
                    (let* ((geom (StreamingSiliconSession-geom-alist sess))
                           (slot-bytes (cdr (assq 'slot-bytes geom)))
                           (eff-chunk (or opt-chunk (StreamingSiliconSession-chunk-tokens sess)))
                           (st (StreamingSiliconSession-state sess))
                           (is-parked? (or (eq? st 'parked) (eq? st 'completed)))
                           (plan (plan-streaming-segment-resume
                                   (StreamingSiliconSession-tenant-domain sess) req-tenant is-parked?
                                   (StreamingSiliconSession-created-ms sess)
                                   (StreamingSiliconSession-ttl-ms sess) now
                                   (StreamingSiliconSession-committed-seq sess) resume-cursor
                                   (StreamingSiliconSession-total-tokens sess) eff-chunk
                                   audit-exact?: (StreamingSiliconSession-audit-exact? sess)
                                   live-firewall-quarantined?: fw-q?
                                   override-uma?: ov-uma? override-avail-mib: ov-avail
                                   override-pressure-level: ov-press override-probe-ok?: ov-probe-ok?
                                   min-avail-floor-mib: min-floor tier-trigger-avail-mib: tier-trig
                                   auto-tier-requested?: (StreamingSiliconSession-auto-tier-requested? sess)
                                   n-experts: (cdr (assq 'n-experts geom))
                                   idle-slots: idle-now
                                   active-bytes: (* act-now slot-bytes) idle-bytes: (* idle-now slot-bytes)
                                   incoming-bytes: slot-bytes
                                   static-cap-bytes: (StreamingSiliconFabricRegistry-static-cap-bytes reg)
                                   headroom-bps: (StreamingSiliconFabricRegistry-headroom-bps reg)
                                   min-reserve-bytes: (StreamingSiliconFabricRegistry-min-reserve-bytes reg)
                                   fallback-bytes: (StreamingSiliconFabricRegistry-fallback-bytes reg)))
                           (act (cdr (assq 'segment-action plan)))
                           (cstat (cdr (assq 'cursor-status plan))))
                      (cond
                       ((eq? act 'reject-tenant)
                        (StreamingSiliconFabricRegistry-tenant-rejected-total-set!
                          reg (+ (StreamingSiliconFabricRegistry-tenant-rejected-total reg) 1))
                        (list 'reject 403 "forbidden-tenant-mismatch" plan))
                       ((eq? act 'reject-state)
                        (list 'reject 409 "session-not-resumable" plan))
                       ((eq? act 'reject-expired)
                        (when (eq? st 'parked) (%bump-parked-count! reg -1))
                        (StreamingSiliconSession-state-set! sess 'expired)
                        (StreamingSiliconFabricRegistry-expired-rejected-total-set!
                          reg (+ (StreamingSiliconFabricRegistry-expired-rejected-total reg) 1))
                        (list 'reject 410 "checkpoint-expired" plan))
                       ((eq? act 'reject-cursor)
                        (cond
                         ((eq? cstat 'replay)
                          (StreamingSiliconFabricRegistry-replay-rejected-total-set!
                            reg (+ (StreamingSiliconFabricRegistry-replay-rejected-total reg) 1))
                          (list 'reject 409 "cursor-replay-duplicate-blocked" plan))
                         ((eq? cstat 'ahead)
                          (StreamingSiliconFabricRegistry-ahead-rejected-total-set!
                            reg (+ (StreamingSiliconFabricRegistry-ahead-rejected-total reg) 1))
                          (list 'reject 409 "cursor-ahead-gap-blocked" plan))
                         (else (list 'reject 400 "cursor-invalid" plan))))
                       ((eq? act 'complete)
                        (when (eq? st 'parked) (%bump-parked-count! reg -1))
                        (StreamingSiliconSession-state-set! sess 'completed)
                        (list 'complete sess plan))
                       ((eq? act 'park-pressure)
                        (list 'stay sess plan))
                       ((not (eq? st 'parked))
                        (list 'reject 409 "session-already-active-or-completed" plan))
                       (else
                        (%bump-parked-count! reg -1)
                        (StreamingSiliconSession-state-set! sess 'active)
                        (list 'exec sess plan))))))))))
    (case (car claim)
      ((missing) (values #f 404 "application/json" "checkpoint-not-found" '()))
      ((reject) (values #f (list-ref claim 1) "application/json" (list-ref claim 2) (list-ref claim 3)))
      ((complete)
       (let* ((sess (list-ref claim 1))
              (plan (list-ref claim 2))
              (tot (StreamingSiliconSession-total-tokens sess))
              (sse (string-append
                     (encode-streaming-fabric-sse-frame
                       'wave-complete tot
                       (list (cons "checkpoint_id" checkpoint-id) (cons "committed_seq" tot)
                             (cons "total_tokens" tot) (cons "emit_count" 0) (cons "complete" #t)))
                     "data: [DONE]\n\n")))
         (values #t 200 "text/event-stream" sse
                 (append (list (cons 'checkpoint-id checkpoint-id) (cons 'complete? #t)) plan))))
      ((stay)
       (let* ((sess (list-ref claim 1))
              (plan (list-ref claim 2))
              (ev-now (%ssf-evict-for-plan! bank plan))
              (cseq (StreamingSiliconSession-committed-seq sess))
              (rem (- (StreamingSiliconSession-total-tokens sess) cseq))
              (slot-bytes (cdr (assq 'slot-bytes (StreamingSiliconSession-geom-alist sess)))))
         (values #t 200 "text/event-stream"
                 (%ssf-format-pressure-park-sse checkpoint-id req-tenant cseq rem ev-now slot-bytes plan)
                 (append (list (cons 'checkpoint-id checkpoint-id)
                               (cons 'evicted-idle-slots ev-now) (cons 'pinned-leases 0))
                         plan))))
      ((exec)
       (let* ((sess (list-ref claim 1))
              (plan (list-ref claim 2))
              (act (cdr (assq 'segment-action plan)))
              (geom (StreamingSiliconSession-geom-alist sess))
              (esc-in (StreamingSiliconSession-escape-alist sess))
              (slot-bytes (cdr (assq 'slot-bytes geom)))
              (ev-now (%ssf-evict-for-plan! bank plan))
              (committed? (make-atomic-box #f)))
         (let-values (((aok? acode lease-or-err)
                       (dual-silicon-bank-acquire!
                         bank req-tenant
                         (cdr (assq 'n-layers geom)) (cdr (assq 'n-experts geom))
                         (cdr (assq 'hidden-dim geom)) (cdr (assq 'sffn geom))
                         (cdr (assq 'shffn geom)) (cdr (assq 'b-logical geom))
                         (cdr (assq 'top-k geom)) (cdr (assq 'vocab-size geom))
                         (cdr (assq 'n-reqs geom)) (cdr (assq 'cand-count geom)))))
           (if (not aok?)
               (begin
                 (%with-ssf-lock reg
                   (lambda ()
                     (when (eq? (StreamingSiliconSession-state sess) 'active)
                       (StreamingSiliconSession-state-set! sess 'parked)
                       (%bump-parked-count! reg 1))))
                 (values #f acode "application/json" lease-or-err plan))
               (dynamic-wind
                 void
                 (lambda ()
                   (let* ((es (cdr (assq 'emit-start plan)))
                          (ee (cdr (assq 'emit-end plan)))
                          (ec (cdr (assq 'emit-count plan)))
                          (tot (StreamingSiliconSession-total-tokens sess))
                          (done? (= ee tot))
                          (eff-audit? (cdr (assq 'effective-audit-exact? plan)))
                          (raw-tps (cdr (assq 'raw-neural-tok-s esc-in)))
                          (esc (plan-escape-compaction
                                 req-tenant tot (cdr (assq 'cand-think-elide esc-in))
                                 (cdr (assq 'cand-jump-fwd esc-in)) #t #t #t #t
                                 (cdr (assq 'draft-window esc-in))
                                 (StreamingSiliconSession-audit-exact? sess) fw-q?))
                          (eff-tps (compute-effective-task-tok-s
                                     raw-tps tot (cdr (assq 'residual-tokens esc))))
                          (exec-meta (if (procedure? seg-exec-fn)
                                         (seg-exec-fn lease-or-err es ee eff-audit? fw-q?)
                                         '())))
                     (%with-ssf-lock reg
                       (lambda ()
                         (StreamingSiliconSession-committed-seq-set! sess ee)
                         (StreamingSiliconSession-state-set! sess (if done? 'completed 'parked))
                         (unless done? (%bump-parked-count! reg 1))
                         (StreamingSiliconSession-last-firewall-quarantined?-set! sess fw-q?)
                         (StreamingSiliconFabricRegistry-streams-resumed-set!
                           reg (+ (StreamingSiliconFabricRegistry-streams-resumed reg) 1))
                         (StreamingSiliconFabricRegistry-emitted-tokens-total-set!
                           reg (+ (StreamingSiliconFabricRegistry-emitted-tokens-total reg) ec))
                         (when done?
                           (StreamingSiliconFabricRegistry-streams-completed-set!
                             reg (+ (StreamingSiliconFabricRegistry-streams-completed reg) 1)))
                         (when (eq? act 'emit-quarantine)
                           (StreamingSiliconFabricRegistry-quarantine-downgrades-total-set!
                             reg (+ (StreamingSiliconFabricRegistry-quarantine-downgrades-total reg) 1)))
                         (atomic-box-set! committed? #t)))
                     (values #t 200 "text/event-stream"
                             (%ssf-format-emitted-segment-sse
                               checkpoint-id req-tenant act plan lease-or-err tot slot-bytes ev-now eff-tps exec-meta)
                             (append (list (cons 'checkpoint-id checkpoint-id)
                                           (cons 'cache-hit? (DualSiliconLease-cache-hit? lease-or-err))
                                           (cons 'slot-id (DualSiliconLease-slot-id lease-or-err))
                                           (cons 'evicted-idle-slots ev-now)
                                           (cons 'complete? done?)
                                           (cons 'effective-task-tok-s eff-tps))
                                     plan))))
                 (lambda ()
                   (unless (atomic-box-ref committed?)
                     (%with-ssf-lock reg
                       (lambda ()
                         (when (eq? (StreamingSiliconSession-state sess) 'active)
                           (StreamingSiliconSession-state-set! sess 'parked)
                           (%bump-parked-count! reg 1)))))
                   (dual-silicon-bank-release! bank lease-or-err))))))))))

(def (reap-streaming-silicon-sessions! (reg : StreamingSiliconFabricRegistry)
                                       now-ms: (opt-now-ms #f))
  (let ((now (or opt-now-ms (%ssf-now-ms))))
    (%with-ssf-lock reg
      (lambda ()
        (let ((reaped 0))
          (hash-for-each
            (lambda (_k sess)
              (when (eq? (StreamingSiliconSession-state sess) 'parked)
                (let ((created (StreamingSiliconSession-created-ms sess))
                      (ttl (min +rsb-max-ttl-ms+ (StreamingSiliconSession-ttl-ms sess))))
                  (when (or (< now created) (> (- now created) ttl))
                    (StreamingSiliconSession-state-set! sess 'expired)
                    (set! reaped (fx+ reaped 1))))))
            (StreamingSiliconFabricRegistry-sessions reg))
          (when (fx> reaped 0)
            (%bump-parked-count! reg (fx- 0 reaped)))
          (StreamingSiliconFabricRegistry-expired-rejected-total-set!
            reg (+ (StreamingSiliconFabricRegistry-expired-rejected-total reg) reaped))
          reaped)))))

(def (streaming-silicon-fabric-telemetry (reg : StreamingSiliconFabricRegistry))
  (%with-ssf-lock reg
    (lambda ()
      (let ((parked 0) (active 0) (completed 0) (expired 0))
        (hash-for-each
          (lambda (_k s)
            (case (StreamingSiliconSession-state s)
              ((parked) (set! parked (+ parked 1)))
              ((active) (set! active (+ active 1)))
              ((completed) (set! completed (+ completed 1)))
              ((expired) (set! expired (+ expired 1)))))
          (StreamingSiliconFabricRegistry-sessions reg))
        (list
          (cons 'hardware-ssf-caps (streaming-silicon-fabric-caps))
          (cons 'max-sessions (StreamingSiliconFabricRegistry-max-sessions reg))
          (cons 'static-cap-bytes (StreamingSiliconFabricRegistry-static-cap-bytes reg))
          (cons 'headroom-bps (StreamingSiliconFabricRegistry-headroom-bps reg))
          (cons 'min-reserve-bytes (StreamingSiliconFabricRegistry-min-reserve-bytes reg))
          (cons 'fallback-bytes (StreamingSiliconFabricRegistry-fallback-bytes reg))
          (cons 'parked-sessions parked)
          (cons 'active-sessions active)
          (cons 'completed-sessions completed)
          (cons 'expired-sessions expired)
          (cons 'streams-started (StreamingSiliconFabricRegistry-streams-started reg))
          (cons 'streams-parked (StreamingSiliconFabricRegistry-streams-parked reg))
          (cons 'streams-resumed (StreamingSiliconFabricRegistry-streams-resumed reg))
          (cons 'streams-completed (StreamingSiliconFabricRegistry-streams-completed reg))
          (cons 'emitted-tokens-total (StreamingSiliconFabricRegistry-emitted-tokens-total reg))
          (cons 'replay-rejected-total (StreamingSiliconFabricRegistry-replay-rejected-total reg))
          (cons 'ahead-rejected-total (StreamingSiliconFabricRegistry-ahead-rejected-total reg))
          (cons 'tenant-rejected-total (StreamingSiliconFabricRegistry-tenant-rejected-total reg))
          (cons 'expired-rejected-total (StreamingSiliconFabricRegistry-expired-rejected-total reg))
          (cons 'quarantine-downgrades-total (StreamingSiliconFabricRegistry-quarantine-downgrades-total reg)))))))

(def StreamingSiliconFabric.
  (force-object
    (.o feature-name: 'emmu-streaming-silicon-fabric
        caps:         +ssf-cap-all+
        max-sessions: +ssf-default-max-sessions+
        make-registry: make-streaming-silicon-fabric-registry
        plan-start:    plan-streaming-segment-start
        plan-resume:   plan-streaming-segment-resume
        start-wave!:   start-streaming-silicon-wave!
        resume-wave!:  resume-streaming-silicon-wave!
        reap!:         reap-streaming-silicon-sessions!
        telemetry:     streaming-silicon-fabric-telemetry)))

(def (streaming-silicon-fabric-sealed?) => :boolean
  (and (fx= +ssf-cap-all+ 31)
       (fx= +ssf-default-max-sessions+ 64)
       (and StreamingSiliconFabric. #t)))
