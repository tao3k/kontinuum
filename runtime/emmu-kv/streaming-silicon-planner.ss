;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Segment Planning, UMA Headroom Probing & SSE Frame Encoding for
;;; `Runtime.emmu +streaming-silicon-fabric` (`runtime/emmu-kv/streaming-silicon-planner.ss`).
;;;
;;; Extracted from `streaming-silicon-fabric.ss` per Vyzo `26.02` modular style while
;;; preserving 100% export and binary struct ABI stability in the facade.

(import (only-in :std/encoding/json json->string)
        :tao3k/kontinuum/runtime/emmu-kv/silicon-bank-planner
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export +ssf-cap-all+ +ssf-default-static-cap-bytes+ +ssf-default-headroom-bps+
        +ssf-default-min-reserve-bytes+ +ssf-default-fallback-bytes+
        +ssf-default-max-sessions+ +ssf-max-chunk-tokens+ +ssf-max-total-tokens+
        streaming-silicon-fabric-caps emmu-has-streaming-silicon-fabric?
        estimate-dual-substrate-slot-bytes plan-streaming-segment-start
        plan-streaming-segment-resume encode-streaming-fabric-sse-frame
        %ssf-now-ms %ssf-u32-nonneg %ssf-u64-nonneg
        %ssf-evict-for-plan! %ssf-format-pressure-park-sse %ssf-format-emitted-segment-sse)

(declare (block) (standard-bindings) (extended-bindings))

(def +ssf-cap-all+                   31)
(def +ssf-default-static-cap-bytes+  268435456)
(def +ssf-default-headroom-bps+      2500)
(def +ssf-default-min-reserve-bytes+ 536870912)
(def +ssf-default-fallback-bytes+    67108864)
(def +ssf-default-max-sessions+      64)
(def +ssf-max-chunk-tokens+          256)
(def +ssf-max-total-tokens+          65536)

(def (%ssf-now-ms)
  (inexact->exact (floor (* (host-clock-now-s) 1000.0))))

(def (%ssf-u32-nonneg x)
  (cond
   ((fixnum? x) (if (fx>= x 0) (if (fx<= x 4294967295) x 4294967295) 0))
   ((and (integer? x) (exact? x) (>= x 0)) (min x 4294967295))
   (else 0)))

(def (%ssf-u64-nonneg x)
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
    (values (%ssf-u32-nonneg ov-avail) (%ssf-u32-nonneg ov-press) (if ov-probe-ok? #t #f))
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
    (%ssf-u32-nonneg n-layers) (%ssf-u32-nonneg n-experts)
    (%ssf-u32-nonneg hidden-dim) (%ssf-u32-nonneg sffn)
    (%ssf-u32-nonneg shffn) (%ssf-u32-nonneg vocab-size)
    (%ssf-u32-nonneg max-reqs) (%ssf-u32-nonneg max-cands)))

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
          (%ssf-u64-nonneg tenant-domain) (if audit-exact? #t #f) (if fw-q? #t #f)
          avail-mib (%ssf-u32-nonneg min-floor) (%ssf-u32-nonneg tier-trig)
          press-lvl probe-ok?
          (if cold-active? #t #f) (if auto-tier? #t #f)
          (%ssf-u32-nonneg n-experts) (%ssf-u32-nonneg n-hot-pinned)
          (%ssf-u32-nonneg min-hot-floor) (%ssf-u32-nonneg vpt-bank-count)
          (%ssf-u32-nonneg idle-slots) (%ssf-u32-nonneg parked-count)
          (%ssf-u32-nonneg max-parked) (%ssf-u32-nonneg total-tokens)
          (%ssf-u32-nonneg chunk-tokens)
          (%ssf-u64-nonneg active-bytes) (%ssf-u64-nonneg idle-bytes)
          (%ssf-u64-nonneg incoming-bytes) (%ssf-u64-nonneg static-cap)
          (%ssf-u64-nonneg headroom-bps) (%ssf-u64-nonneg min-reserve)
          (%ssf-u64-nonneg fallback-bytes)))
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
          (%ssf-u64-nonneg owner-tenant) (%ssf-u64-nonneg req-tenant)
          (if is-parked? #t #f)
          (%ssf-u64-nonneg created-ms) (%ssf-u64-nonneg ttl-ms) (%ssf-u64-nonneg now-ms)
          (%ssf-u32-nonneg committed-seq) (%ssf-u32-nonneg resume-cursor)
          (%ssf-u32-nonneg total-tokens) (%ssf-u32-nonneg chunk-tokens)
          (if audit-exact? #t #f) (if fw-q? #t #f)
          avail-mib (%ssf-u32-nonneg min-floor) (%ssf-u32-nonneg tier-trig)
          press-lvl probe-ok?
          (if cold-active? #t #f) (if auto-tier? #t #f)
          (%ssf-u32-nonneg n-experts) (%ssf-u32-nonneg n-hot-pinned)
          (%ssf-u32-nonneg min-hot-floor) (%ssf-u32-nonneg vpt-bank-count)
          (%ssf-u32-nonneg idle-slots)
          (%ssf-u64-nonneg active-bytes) (%ssf-u64-nonneg idle-bytes)
          (%ssf-u64-nonneg incoming-bytes) (%ssf-u64-nonneg static-cap)
          (%ssf-u64-nonneg headroom-bps) (%ssf-u64-nonneg min-reserve)
          (%ssf-u64-nonneg fallback-bytes)))
      %pack-segment-plan)))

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

(def (%build-token-indices start-seq end-seq)
  (let lp ((i (:- end-seq :fixnum)) (acc '()))
    (if (fx<= i (:- start-seq :fixnum))
      acc
      (let ((prev (fx- i 1)))
        (lp prev (cons prev acc))))))

(def (%ssf-evict-for-plan! bank plan)
  (let ((ev-want (cdr (assq 'evict-idle-slots-target plan))))
    (if (> ev-want 0) (dual-silicon-bank-evict-under-pressure! bank ev-want) 0)))

(def (%ssf-format-pressure-park-sse sid tenant cseq rem ev-now slot-bytes plan)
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

(def (%ssf-format-emitted-segment-sse sid tenant act plan lease tot slot-bytes ev-now eff-tps exec-meta)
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
