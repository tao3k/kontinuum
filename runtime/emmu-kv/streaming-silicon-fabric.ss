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

(import (only-in :std/encoding/json json->string)
        (only-in :clan/poo/object .o force-object)
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/runtime/emmu-kv/silicon-bank-planner
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/std/ops/simd-kernels
        :tao3k/kontinuum/runtime/emmu-kv/emmu-attention-kernels
        :tao3k/kontinuum/runtime/emmu-kv/wave-engine
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/spec-orchestrator
        :tao3k/kontinuum/runtime/emmu-kv/logits-sampler
        :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
        :tao3k/kontinuum/runtime/emmu-kv/escape-residency-wave
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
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

(def +ssf-cap-all+                   31)
(def +ssf-default-static-cap-bytes+  268435456)
(def +ssf-default-headroom-bps+      2500)
(def +ssf-default-min-reserve-bytes+ 536870912)
(def +ssf-default-fallback-bytes+    67108864)
(def +ssf-default-max-sessions+      64)
(def +ssf-max-chunk-tokens+          256)
(def +ssf-max-total-tokens+          65536)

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

(def (%now-ms)
  (inexact->exact (floor (* (host-clock-now-s) 1000.0))))

(def (%with-ssf-lock (reg : StreamingSiliconFabricRegistry) thunk)
  (with-completion-fifo-gate (StreamingSiliconFabricRegistry-mu reg) (thunk)))

(def (%u32-nonneg x)
  (cond
   ((fixnum? x) (if (fx>= x 0) (if (fx<= x 4294967295) x 4294967295) 0))
   ((and (integer? x) (exact? x) (>= x 0)) (min x 4294967295))
   (else 0)))

(def (%u64-nonneg x)
  (cond
   ((fixnum? x) (if (fx>= x 0) x 0))
   ((and (integer? x) (exact? x) (>= x 0)) (min x 18446744073709551615))
   (else 0)))

(def (%decode-segment-action code)
  (case code
    ((0) 'emit-accel) ((1) 'emit-quarantine) ((2) 'park-pressure)
    ((3) 'complete) ((4) 'reject-tenant) ((5) 'reject-cursor)
    ((6) 'reject-state) ((7) 'reject-expired) ((8) 'reject-capacity)
    (else 'reject-state)))

(def (%decode-cursor-status code)
  (case code ((0) 'ok) ((1) 'done) ((2) 'replay) ((3) 'ahead) (else 'invalid)))

(def (%decode-residency-action code)
  (case code
    ((0) 'hold) ((1) 'activate-cold-tier) ((2) 'restore-full)
    (else 'suspend-host)))

(def (%ssf-probe-uma ov-uma? ov-avail ov-press ov-probe-ok?)
  (if ov-uma?
    (values (%u32-nonneg ov-avail) (%u32-nonneg ov-press) (if ov-probe-ok? #t #f))
    (let ((uma (make-u32vector 4 0)))
      (if (= (host-probe-uma-headroom! uma) 0)
        (values (u32vector-ref uma 0) (u32vector-ref uma 2) #t)
        (values 0 2 #f)))))

(def (streaming-silicon-fabric-caps) +ssf-cap-all+)

(def (emmu-has-streaming-silicon-fabric?)
  (= (streaming-silicon-fabric-caps) +ssf-cap-all+))

(def (estimate-dual-substrate-slot-bytes n-layers n-experts hidden-dim
                                         sffn shffn vocab-size max-reqs max-cands)
  (ssf-estimate-dual-slot-bytes-pure
    (%u32-nonneg n-layers) (%u32-nonneg n-experts)
    (%u32-nonneg hidden-dim) (%u32-nonneg sffn)
    (%u32-nonneg shffn) (%u32-nonneg vocab-size)
    (%u32-nonneg max-reqs) (%u32-nonneg max-cands)))

(def (%pack-segment-plan seg-act cstat res-act eff-audit? force-full? allow-esc?
                         pinned es ee ec next-seq evict-idle byte-ok?
                         avail-mib press-lvl probe-ok? eff-budget need-evict)
  (list
    (cons 'segment-action (%decode-segment-action seg-act))
    (cons 'cursor-status (%decode-cursor-status cstat))
    (cons 'residency-action (%decode-residency-action res-act))
    (cons 'effective-audit-exact? eff-audit?)
    (cons 'force-full-restore? force-full?)
    (cons 'allow-escape-compaction? allow-esc?)
    (cons 'pinned-leases-required pinned)
    (cons 'emit-start es)
    (cons 'emit-end ee)
    (cons 'emit-count ec)
    (cons 'next-committed-seq next-seq)
    (cons 'evict-idle-slots-target evict-idle)
    (cons 'byte-admit-ok? byte-ok?)
    (cons 'live-avail-mib avail-mib)
    (cons 'live-pressure-level press-lvl)
    (cons 'live-probe-ok? probe-ok?)
    (cons 'effective-byte-budget eff-budget)
    (cons 'need-evict-bytes need-evict)))

(def (plan-streaming-segment-start tenant-domain
                                   total-tokens: (total-tokens 64) chunk-tokens: (chunk-tokens 16)
                                   audit-exact?: (audit-exact? #f) firewall-quarantined?: (fw-q? #f)
                                   override-uma?: (ov-uma? #f) override-avail-mib: (ov-avail 16384)
                                   override-pressure-level: (ov-press 0) override-probe-ok?: (ov-probe-ok? #t)
                                   min-avail-floor-mib: (min-floor 4096) tier-trigger-avail-mib: (tier-trig 10240)
                                   cold-tier-active?: (cold-active? #f) auto-tier-requested?: (auto-tier? #t)
                                   n-experts: (n-experts 64) n-hot-pinned: (n-hot-pinned 16)
                                   min-hot-floor: (min-hot-floor 8) vpt-bank-count: (vpt-bank-count 4)
                                   idle-slots: (idle-slots 0) parked-count: (parked-count 0)
                                   max-parked: (max-parked +ssf-default-max-sessions+)
                                   active-bytes: (active-bytes 0) idle-bytes: (idle-bytes 0)
                                   incoming-bytes: (incoming-bytes 0)
                                   static-cap-bytes: (static-cap +ssf-default-static-cap-bytes+)
                                   headroom-bps: (headroom-bps +ssf-default-headroom-bps+)
                                   min-reserve-bytes: (min-reserve +ssf-default-min-reserve-bytes+)
                                   fallback-bytes: (fallback-bytes +ssf-default-fallback-bytes+))
  (let-values (((avail-mib press-lvl probe-ok?)
                (%ssf-probe-uma ov-uma? ov-avail ov-press ov-probe-ok?)))
    (call-with-values
      (lambda ()
        (ssf-plan-stream-start-pure
          (%u64-nonneg tenant-domain) (if audit-exact? #t #f) (if fw-q? #t #f)
          avail-mib (%u32-nonneg min-floor) (%u32-nonneg tier-trig)
          press-lvl probe-ok?
          (if cold-active? #t #f) (if auto-tier? #t #f)
          (%u32-nonneg n-experts) (%u32-nonneg n-hot-pinned)
          (%u32-nonneg min-hot-floor) (%u32-nonneg vpt-bank-count)
          (%u32-nonneg idle-slots) (%u32-nonneg parked-count)
          (%u32-nonneg max-parked) (%u32-nonneg total-tokens)
          (%u32-nonneg chunk-tokens)
          (%u64-nonneg active-bytes) (%u64-nonneg idle-bytes)
          (%u64-nonneg incoming-bytes) (%u64-nonneg static-cap)
          (%u64-nonneg headroom-bps) (%u64-nonneg min-reserve)
          (%u64-nonneg fallback-bytes)))
      %pack-segment-plan)))

(def (plan-streaming-segment-resume owner-tenant req-tenant is-parked?
                                    created-ms ttl-ms now-ms
                                    committed-seq resume-cursor total-tokens chunk-tokens
                                    audit-exact?: (audit-exact? #f) live-firewall-quarantined?: (fw-q? #f)
                                    override-uma?: (ov-uma? #f) override-avail-mib: (ov-avail 16384)
                                    override-pressure-level: (ov-press 0) override-probe-ok?: (ov-probe-ok? #t)
                                    min-avail-floor-mib: (min-floor 4096) tier-trigger-avail-mib: (tier-trig 10240)
                                    cold-tier-active?: (cold-active? #f) auto-tier-requested?: (auto-tier? #t)
                                    n-experts: (n-experts 64) n-hot-pinned: (n-hot-pinned 16)
                                    min-hot-floor: (min-hot-floor 8) vpt-bank-count: (vpt-bank-count 4)
                                    idle-slots: (idle-slots 0) active-bytes: (active-bytes 0)
                                    idle-bytes: (idle-bytes 0) incoming-bytes: (incoming-bytes 0)
                                    static-cap-bytes: (static-cap +ssf-default-static-cap-bytes+)
                                    headroom-bps: (headroom-bps +ssf-default-headroom-bps+)
                                    min-reserve-bytes: (min-reserve +ssf-default-min-reserve-bytes+)
                                    fallback-bytes: (fallback-bytes +ssf-default-fallback-bytes+))
  (let-values (((avail-mib press-lvl probe-ok?)
                (%ssf-probe-uma ov-uma? ov-avail ov-press ov-probe-ok?)))
    (call-with-values
      (lambda ()
        (ssf-plan-stream-resume-pure
          (%u64-nonneg owner-tenant) (%u64-nonneg req-tenant)
          (if is-parked? #t #f)
          (%u64-nonneg created-ms) (%u64-nonneg ttl-ms) (%u64-nonneg now-ms)
          (%u32-nonneg committed-seq) (%u32-nonneg resume-cursor)
          (%u32-nonneg total-tokens) (%u32-nonneg chunk-tokens)
          (if audit-exact? #t #f) (if fw-q? #t #f)
          avail-mib (%u32-nonneg min-floor) (%u32-nonneg tier-trig)
          press-lvl probe-ok?
          (if cold-active? #t #f) (if auto-tier? #t #f)
          (%u32-nonneg n-experts) (%u32-nonneg n-hot-pinned)
          (%u32-nonneg min-hot-floor) (%u32-nonneg vpt-bank-count)
          (%u32-nonneg idle-slots)
          (%u64-nonneg active-bytes) (%u64-nonneg idle-bytes)
          (%u64-nonneg incoming-bytes) (%u64-nonneg static-cap)
          (%u64-nonneg headroom-bps) (%u64-nonneg min-reserve)
          (%u64-nonneg fallback-bytes)))
      %pack-segment-plan)))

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
      cap (%u64-nonneg static-cap) (min 8000 (%u64-nonneg headroom-bps))
      (%u64-nonneg min-reserve) (%u64-nonneg fallback-bytes)
      1 (make-hash-table) 0 0 0 0 0 0 0 0 0 0 0 0 0)))

(def (%write-json-val! v p)
  (cond
   ((eq? v #t) (display "true" p))
   ((eq? v #f) (display "false" p))
   ((fixnum? v) (display v p))
   ((and (integer? v) (exact? v)) (display v p))
   ((real? v)
    (if (finite? v)
      (let* ((scaled (inexact->exact (round (* v 1000.0))))
             (neg? (< scaled 0)) (mag (abs scaled))
             (wh (quotient mag 1000)) (fr (remainder mag 1000)))
        (when neg? (write-char #\- p))
        (display wh p) (write-char #\. p)
        (when (< fr 100) (write-char #\0 p))
        (when (< fr 10) (write-char #\0 p))
        (display fr p))
      (display "null" p)))
   ((symbol? v) (display (json->string (symbol->string v)) p))
   ((string? v) (display (json->string v) p))
   ((list? v)
    (write-char #\[ p)
    (let lp ((xs v) (first? #t))
      (when (pair? xs)
        (unless first? (write-char #\, p))
        (%write-json-val! (car xs) p)
        (lp (cdr xs) #f)))
    (write-char #\] p))
   (else (display "null" p))))

(def (%write-alist-json! pairs p)
  (write-char #\{ p)
  (let lp ((xs pairs) (first? #t))
    (when (pair? xs)
      (unless first? (write-char #\, p))
      (let ((kv (car xs)))
        (display (json->string (car kv)) p)
        (write-char #\: p)
        (%write-json-val! (cdr kv) p))
      (lp (cdr xs) #f)))
  (write-char #\} p))

(def (encode-streaming-fabric-sse-frame event-kind cursor-id payload-pairs)
  (call-with-output-string
    (lambda (p)
      (when (and (integer? cursor-id) (>= cursor-id 0))
        (display "id: " p) (display cursor-id p) (write-char #\newline p))
      (display "event: " p)
      (display (if (symbol? event-kind) (symbol->string event-kind) event-kind) p)
      (display "\ndata: " p)
      (%write-alist-json! payload-pairs p)
      (display "\n\n" p))))

(def (%count-parked-sessions (reg : StreamingSiliconFabricRegistry))
  (StreamingSiliconFabricRegistry-parked-count reg))

(def (%bump-parked-count! (reg : StreamingSiliconFabricRegistry) (delta : :fixnum))
  (let ((nxt (fx+ (:- (StreamingSiliconFabricRegistry-parked-count reg) :fixnum) delta)))
    (StreamingSiliconFabricRegistry-parked-count-set! reg (if (fx> nxt 0) nxt 0))))

(def (%build-token-indices start-seq end-seq)
  (let lp ((i (:- end-seq :fixnum)) (acc '()))
    (if (fx<= i (:- start-seq :fixnum))
      acc
      (let ((prev (fx- i 1)))
        (lp prev (cons prev acc))))))

(def (%evict-for-plan! bank plan)
  (let ((ev-want (cdr (assq 'evict-idle-slots-target plan))))
    (if (> ev-want 0) (dual-silicon-bank-evict-under-pressure! bank ev-want) 0)))

(def (%format-pressure-park-sse sid tenant cseq rem ev-now slot-bytes plan)
  (encode-streaming-fabric-sse-frame
    'pressure-parked cseq
    (list (cons "checkpoint_id" sid)
          (cons "tenant_domain" tenant)
          (cons "resume_cursor" cseq)
          (cons "remaining_tokens" rem)
          (cons "pinned_leases" 0)
          (cons "evicted_idle_slots" ev-now)
          (cons "effective_byte_budget" (cdr (assq 'effective-byte-budget plan)))
          (cons "slot_bytes" slot-bytes)
          (cons "live_avail_mib" (cdr (assq 'live-avail-mib plan)))
          (cons "live_pressure_level" (cdr (assq 'live-pressure-level plan))))))

(def (%format-emitted-segment-sse sid tenant act plan lease tot slot-bytes ev-now eff-tps exec-meta)
  (let* ((es (cdr (assq 'emit-start plan)))
         (ee (cdr (assq 'emit-end plan)))
         (ec (cdr (assq 'emit-count plan)))
         (done? (= ee tot))
         (q-frame
          (if (eq? act 'emit-quarantine)
              (encode-streaming-fabric-sse-frame
                'quarantine-rollback es
                (list (cons "checkpoint_id" sid)
                      (cons "tenant_domain" tenant)
                      (cons "effective_audit_exact" #t)
                      (cons "force_full_restore" #t)
                      (cons "allow_escape_compaction" #f)))
              ""))
         (chunk-frame
          (encode-streaming-fabric-sse-frame
            'token-chunk ee
            (append
              (list (cons "checkpoint_id" sid)
                    (cons "tenant_domain" tenant)
                    (cons "segment_action" act)
                    (cons "emit_start" es)
                    (cons "emit_end" ee)
                    (cons "emit_count" ec)
                    (cons "next_cursor" ee)
                    (cons "total_tokens" tot)
                    (cons "token_seqs" (%build-token-indices es ee))
                    (cons "cache_hit" (DualSiliconLease-cache-hit? lease))
                    (cons "slot_id" (DualSiliconLease-slot-id lease))
                    (cons "effective_audit_exact" (cdr (assq 'effective-audit-exact? plan)))
                    (cons "allow_escape_compaction" (cdr (assq 'allow-escape-compaction? plan)))
                    (cons "effective_byte_budget" (cdr (assq 'effective-byte-budget plan)))
                    (cons "slot_bytes" slot-bytes)
                    (cons "evicted_idle_slots" ev-now)
                    (cons "effective_task_tok_s" eff-tps))
              exec-meta)))
         (tail-frame
          (if done?
              (string-append
                (encode-streaming-fabric-sse-frame
                  'wave-complete ee
                  (list (cons "checkpoint_id" sid)
                        (cons "committed_seq" ee)
                        (cons "total_tokens" tot)
                        (cons "complete" #t)))
                "data: [DONE]\n\n")
              "")))
    (string-append q-frame chunk-frame tail-frame)))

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
  (let* ((now (or opt-now-ms (%now-ms)))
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
         (ev-now (%evict-for-plan! bank plan))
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
                  (%format-pressure-park-sse sid tenant-domain 0 total-tokens ev-now slot-bytes plan)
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
                          (%format-emitted-segment-sse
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
  (let* ((now (or opt-now-ms (%now-ms)))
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
              (ev-now (%evict-for-plan! bank plan))
              (cseq (StreamingSiliconSession-committed-seq sess))
              (rem (- (StreamingSiliconSession-total-tokens sess) cseq))
              (slot-bytes (cdr (assq 'slot-bytes (StreamingSiliconSession-geom-alist sess)))))
         (values #t 200 "text/event-stream"
                 (%format-pressure-park-sse checkpoint-id req-tenant cseq rem ev-now slot-bytes plan)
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
              (ev-now (%evict-for-plan! bank plan))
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
                             (%format-emitted-segment-sse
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
  (let ((now (or opt-now-ms (%now-ms))))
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
