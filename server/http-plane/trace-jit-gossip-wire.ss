;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/trace-jit-gossip-wire
;;; Feature:   Zero-Mutex Cross-Node Wire Codec, Replay Guard & HTTP Route
;;;            Adapter for Relocatable Epistemic Trace-JIT Gossip (`<= 256 B`).
;;;
;;; Exposes 3 composable zero-mutex HTTP endpoints mounted on both the unified
;;; serving plane (`emmu-unified-serving-plane.ss`) and the independent loopback
;;; TCP Byzantine peer listener (`byzantine-gossip-peer-client.ss`):
;;;   - `POST /v1/emmu/gossip/trace-jit/admit`     (admit one CRC32C-framed <= 256B cartridge)
;;;   - `GET  /v1/emmu/gossip/trace-jit/export`    (export promoted local cartridges)
;;;   - `POST /v1/emmu/gossip/trace-jit/sync`      (batch zero-authority peer sync)
;;;   - `POST /v1/emmu/gossip/trace-jit/reconcile` (concurrent multi-peer partition recovery)
;;;
;;; Grounded in:
;;;   - Lean 4: `dev/proofs/lean/persistent-cps-mimo/TraceJitMeshAndActuatorSafety.lean` (`tao3k/lean-poo`)
;;;   - Quint:  `dev/proofs/quint/persistent-cps-mimo-trace-jit/persistent_cps_mimo_trace_jit.qnt`
;;;
;;; Security & Concurrency Invariants:
;;;   - Strictly ZERO raw OS mutexes (uses `completion-fifo-gate`), ZERO C/FFI.
;;;   - Hard `<= 256 B` binary frame ceiling, Castagnoli `CRC32C` wire check,
;;;     bounded replay-dedup window, and FNV-63 seal + `model_digest` + `min_k`
;;;     re-verification on every socket hop; zero raw prompt text ever crosses wire.

(import (only-in :tao3k/kontinuum/std/ops/hash-ops crc32c-subu8vector)
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-trace-jit
        (only-in :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-wave-cascade
                 spec-cascade-admit-trace-gossip!
                 spec-cascade-export-all-trace-gossip)
        (only-in :tao3k/kontinuum/server/wire/route-contract
                 +rc-max-u32+ rc-opt-exact-int)
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing)

(export
  +trace-jit-wire-version+
  +trace-jit-wire-max-bytes+
  +trace-jit-wire-max-batch+
  +trace-jit-replay-window-cap+
  +trace-jit-reconcile-max-peers+
  +trace-jit-reconcile-max-timeout-sec+
  (struct-out trace-jit-replay-window)
  create-trace-jit-replay-window
  trace-jit-replay-window-seen?
  trace-jit-replay-window-record!
  trace-jit-replay-window-check-and-record!
  trace-jit-gossip-frame->wire-hash
  wire-hash->trace-jit-gossip-frame
  parse-trace-jit-reconcile-peers
  export-trace-jit-gossip-wire-state
  admit-trace-jit-gossip-wire-envelope!
  sync-trace-jit-gossip-wire-batch!
  dispatch-trace-jit-gossip-wire-route
  reset-trace-jit-gossip-wire-default-replay!)

(def +trace-jit-wire-version+            1)
(def +trace-jit-wire-max-bytes+          256)
(def +trace-jit-wire-max-batch+          64)
(def +trace-jit-replay-window-cap+       1024)
(def +trace-jit-reconcile-max-peers+     16)
(def +trace-jit-reconcile-max-timeout-sec+ 10.0)
(def +hex-chars+ "0123456789abcdef")

;; ============================================================================
;; 1. Bounded Hex & Castagnoli CRC32C Helpers (Fail-Closed)
;; ============================================================================

(def (%u8v->hex (u8v : :u8vector)) => :string
  (let* ((n   (u8vector-length u8v))
         (out (make-string (fx* n 2))))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) out)
      (let ((b (u8vector-ref u8v i)))
        (string-set! out (fx* i 2)       (string-ref +hex-chars+ (fxarithmetic-shift-right b 4)))
        (string-set! out (fx+ (fx* i 2) 1) (string-ref +hex-chars+ (fxand b #x0F)))))))

(def (%hex-nib (ch : :char)) => :fixnum
  (let ((c (char->integer ch)))
    (cond
      ((and (fx>= c 48) (fx<= c 57))  (fx- c 48))
      ((and (fx>= c 97) (fx<= c 102)) (fx- c 87))
      ((and (fx>= c 65) (fx<= c 70))  (fx- c 55))
      (else -1))))

(def (%hex->u8v-bounded (s : :string) (max-bytes : :fixnum))
  (let ((slen (string-length s)))
    (if (or (fx<= slen 0)
            (fx> slen (fx* max-bytes 2))
            (not (fx= (fxand slen 1) 0)))
      #f
      (let* ((n   (fxarithmetic-shift-right slen 1))
             (out (make-u8vector n 0)))
        (let lp ((i 0))
          (if (fx>= i n)
            out
            (let ((hi (%hex-nib (string-ref s (fx* i 2))))
                  (lo (%hex-nib (string-ref s (fx+ (fx* i 2) 1)))))
              (if (or (fx< hi 0) (fx< lo 0))
                #f
                (begin
                  (u8vector-set! out i (fxior (fxarithmetic-shift-left hi 4) lo))
                  (lp (fx+ i 1)))))))))))

(def (%frame-crc32c (u8v : :u8vector)) => :fixnum
  (:- (crc32c-subu8vector u8v 0 (u8vector-length u8v)) :fixnum))

;; ============================================================================
;; 2. Zero-Mutex Bounded Replay-Deduplication Window (`completion-fifo-gate`)
;; ============================================================================

(defstruct trace-jit-replay-window
  (gate
   seen
   (ring     : :vector)
   (cursor   : :fixnum)
   (cap      : :fixnum)
   (replays  : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#trace-jit-replay-window)

(def (create-trace-jit-replay-window (cap : :fixnum := +trace-jit-replay-window-cap+))
  => trace-jit-replay-window
  (let ((c (fxmax 16 cap)))
    (make-trace-jit-replay-window
      (make-completion-fifo-gate 'trace-jit-replay-window)
      (make-hash-table)
      (make-vector c #f)
      0 c 0)))

(def *default-trace-jit-replay-window* (create-trace-jit-replay-window))

(def (reset-trace-jit-gossip-wire-default-replay!) => :void
  (using (rw *default-trace-jit-replay-window* :- trace-jit-replay-window)
    (with-completion-fifo-gate rw.gate
      (hash-clear! rw.seen)
      (vector-fill! rw.ring #f)
      (set! rw.cursor 0)
      (set! rw.replays 0)))
  (void))

;; Check whether `key` is already in the replay window (incrementing replay counter on hit).
(def (trace-jit-replay-window-seen? (rw : trace-jit-replay-window) (key : :string)) => :boolean
  (using (w rw :- trace-jit-replay-window)
    (with-completion-fifo-gate w.gate
      (if (hash-key? w.seen key)
        (begin
          (set! w.replays (fx+ w.replays 1))
          #t)
        #f))))

;; Record an admitted `key` into the bounded FIFO replay ring (never called for rejected poison frames).
(def (trace-jit-replay-window-record! (rw : trace-jit-replay-window) (key : :string)) => :void
  (using (w rw :- trace-jit-replay-window)
    (with-completion-fifo-gate w.gate
      (unless (hash-key? w.seen key)
        (let ((old (vector-ref w.ring w.cursor)))
          (when (string? old) (hash-remove! w.seen old))
          (vector-set! w.ring w.cursor key)
          (hash-put! w.seen key #t)
          (set! w.cursor (fxmodulo (fx+ w.cursor 1) w.cap))))))
  (void))

;; Atomic check-and-record helper.
(def (trace-jit-replay-window-check-and-record! (rw : trace-jit-replay-window) (key : :string)) => :boolean
  (using (w rw :- trace-jit-replay-window)
    (with-completion-fifo-gate w.gate
      (if (hash-key? w.seen key)
        (begin
          (set! w.replays (fx+ w.replays 1))
          #t)
        (let ((old (vector-ref w.ring w.cursor)))
          (when (string? old) (hash-remove! w.seen old))
          (vector-set! w.ring w.cursor key)
          (hash-put! w.seen key #t)
          (set! w.cursor (fxmodulo (fx+ w.cursor 1) w.cap))
          #f)))))

;; ============================================================================
;; 3. Wire Codec (`u8vector <= 256 B <-> JSON Hash` with CRC32C)
;; ============================================================================

(def (trace-jit-gossip-frame->wire-hash (model-digest : :integer) (frame-u8 : :u8vector))
  (let ((n (u8vector-length frame-u8)))
    (when (or (fx<= n 0) (fx> n +trace-jit-wire-max-bytes+))
      (error "trace-jit-gossip-frame->wire-hash: frame exceeds 256 B ceiling" n))
    (hash ("wire_version" +trace-jit-wire-version+)
          ("model_digest" model-digest)
          ("frame_bytes"  n)
          ("frame_hex"    (%u8v->hex frame-u8))
          ("frame_crc32c" (%frame-crc32c frame-u8)))))

;; Fail-closed decoder returning `(values frame-u8-or-#f model-digest-or-0 reason-sym frame-hex-or-#f)`.
(def (wire-hash->trace-jit-gossip-frame h)
  (if (not (hash-table? h))
    (values #f 0 'wire-envelope-not-object #f)
    (let ((wver (hash-get h "wire_version"))
          (mdig (hash-get h "model_digest"))
          (fhex (hash-get h "frame_hex"))
          (fbyt (hash-get h "frame_bytes"))
          (crc  (hash-get h "frame_crc32c")))
      (cond
        ((not (and (fixnum? wver) (fx= (:- wver :fixnum) +trace-jit-wire-version+)))
         (values #f 0 'wire-version-unsupported #f))
        ((not (and (exact-integer? mdig) (>= mdig 0)))
         (values #f 0 'wire-model-digest-invalid #f))
        ((not (string? fhex))
         (values #f 0 'wire-frame-hex-missing #f))
        ((not (and (fixnum? fbyt)
                   (fx> (:- fbyt :fixnum) 0)
                   (fx<= (:- fbyt :fixnum) +trace-jit-wire-max-bytes+)))
         (values #f 0 'wire-frame-size-exceeds-256b #f))
        ((not (and (exact-integer? crc) (>= crc 0)))
         (values #f 0 'wire-crc32c-invalid #f))
        (else
         (let ((u8 (%hex->u8v-bounded (:- fhex :string) +trace-jit-wire-max-bytes+)))
           (cond
             ((not u8)
              (values #f 0 'wire-frame-hex-invalid-or-oversized #f))
             ((not (fx= (u8vector-length u8) (:- fbyt :fixnum)))
              (values #f 0 'wire-frame-bytes-mismatch #f))
             ((not (= (%frame-crc32c u8) crc))
              (values #f 0 'wire-crc32c-mismatch #f))
             (else
              (values u8 mdig 'ok (:- fhex :string))))))))))

;; ============================================================================
;; 4. Peer Export, Single Admit & Batch Zero-Authority Sync
;; ============================================================================

(def (export-trace-jit-gossip-wire-state
       model-digest: (model-digest : :integer := 0)
       trace-jit-opt: (jit-opt #f)
       max-frames: (max-frames : :fixnum := +trace-jit-wire-max-batch+))
  (let* ((cap (fxmax 1 (fxmin +trace-jit-wire-max-batch+ max-frames)))
         (eff-md (if (epistemic-trace-jit? jit-opt)
                   (epistemic-trace-jit-model-fingerprint (:- jit-opt epistemic-trace-jit))
                   model-digest))
         (frames
           (if (epistemic-trace-jit? jit-opt)
             (let ((acc '()) (cnt 0))
               (hash-for-each
                 (lambda (_ah cart)
                   (when (and (fx< cnt cap) (trace-cartridge? cart))
                     (set! acc (cons (trace-jit-encode-gossip-frame eff-md (:- cart trace-cartridge)) acc))
                     (set! cnt (fx+ cnt 1))))
                 (epistemic-trace-jit-active (:- jit-opt epistemic-trace-jit)))
               (reverse acc))
             (spec-cascade-export-all-trace-gossip eff-md cap)))
         (envs (map (lambda (f) (trace-jit-gossip-frame->wire-hash eff-md f)) frames)))
    (hash ("wire_version" +trace-jit-wire-version+)
          ("model_digest" eff-md)
          ("frame_count"  (length envs))
          ("envelopes"    envs))))

;; Returns `(values http-code admitted? status-sym)`.
(def (admit-trace-jit-gossip-wire-envelope!
       env-h
       trace-jit-opt: (jit-opt #f)
       replay-window-opt: (rw-opt #f))
  (let-values (((u8 mdig reason fhex) (wire-hash->trace-jit-gossip-frame env-h)))
    (if (not u8)
      (values 400 #f reason)
      (let* ((rw   (if (trace-jit-replay-window? rw-opt)
                     (:- rw-opt trace-jit-replay-window)
                     *default-trace-jit-replay-window*))
             (fstr (:- fhex :string)))
        (if (trace-jit-replay-window-seen? rw fstr)
          (values 409 #f 'replay-duplicate)
          (let-values (((ok? st)
                        (if (epistemic-trace-jit? jit-opt)
                          (trace-jit-admit-gossip-frame! (:- jit-opt epistemic-trace-jit) u8)
                          (spec-cascade-admit-trace-gossip! mdig u8))))
            (when ok?
              (trace-jit-replay-window-record! rw fstr))
            (values (if ok? 200 422) ok? st)))))))

(def (sync-trace-jit-gossip-wire-batch!
       payload-ht
       trace-jit-opt: (jit-opt #f)
       replay-window-opt: (rw-opt #f))
  (let ((envs (and (hash-table? payload-ht) (hash-get payload-ht "envelopes"))))
    (if (not (list? envs))
      (hash ("ok" #f) ("error" "missing-envelopes-array"))
      (let lp ((xs envs) (n 0) (admitted 0) (replays 0) (rejected 0) (malformed 0))
        (cond
          ((or (null? xs) (fx>= n +trace-jit-wire-max-batch+))
           (hash ("ok" #t)
                 ("processed" n)
                 ("admitted"  admitted)
                 ("replays"   replays)
                 ("rejected"  rejected)
                 ("malformed" malformed)))
          (else
           (let-values (((code ok? _st)
                         (admit-trace-jit-gossip-wire-envelope!
                           (car xs)
                           trace-jit-opt: jit-opt
                           replay-window-opt: rw-opt)))
             (cond
               (ok?          (lp (cdr xs) (fx+ n 1) (fx+ admitted 1) replays rejected malformed))
               ((fx= code 409) (lp (cdr xs) (fx+ n 1) admitted (fx+ replays 1) rejected malformed))
               ((fx= code 400) (lp (cdr xs) (fx+ n 1) admitted replays rejected (fx+ malformed 1)))
               (else         (lp (cdr xs) (fx+ n 1) admitted replays (fx+ rejected 1) malformed))))))))))

;; ============================================================================
;; 5. Composable Zero-Mutex HTTP Route Dispatcher (`/v1/emmu/gossip/trace-jit/*`)
;; ============================================================================

(def (%tj-json-resp (ok? : :boolean) (code : :fixnum) ht)
  (let ((cp (hash-copy ht)))
    (hash-put! cp "ok" ok?)
    (values code "application/json" (tl-to-json cp))))

(def (%tj-parse-json (body : :string))
  (let ((v (tl-parse-json body)))
    (and (hash-table? v) v)))

;; Validate and parse `peers` JSON array for `POST /v1/emmu/gossip/trace-jit/reconcile`.
;; Matches Lean 4 Theorem 37: strictly enforces `1 <= len <= +trace-jit-reconcile-max-peers+`,
;; non-empty string `"host"`, and exact port integer in `[1 .. 65535]`.
;; Returns `(values peer-pairs-or-#f error-string-or-#f)`.
(def (parse-trace-jit-reconcile-peers peers-val)
  (cond
    ((not (list? peers-val))
     (values #f "invalid-peers-list"))
    (else
     (let ((n (length peers-val)))
       (if (or (fx<= n 0) (fx> n +trace-jit-reconcile-max-peers+))
         (values #f "peers-count-out-of-bounds")
         (let lp ((xs peers-val) (acc '()))
           (if (null? xs)
             (values (reverse acc) #f)
             (let ((e (car xs)))
               (if (not (hash-table? e))
                 (values #f "invalid-peer-entry")
                 (let ((h (hash-get e "host"))
                       (p (hash-get e "port")))
                   (if (and (string? h)
                            (fx> (string-length (:- h :string)) 0)
                            (fx<= (string-length (:- h :string)) 255)
                            (exact-integer? p)
                            (>= p 1)
                            (<= p 65535))
                     (lp (cdr xs) (cons (cons (:- h :string) (:- p :fixnum)) acc))
                     (values #f "invalid-peer-entry"))))))))))))

(def (dispatch-trace-jit-gossip-wire-route
       (method : :string)
       (path   : :string)
       (body   : :string)
       firewall-quarantined?-fn: (fw-quarantined? #f)
       trace-jit-opt:            (jit-opt #f)
       replay-window-opt:        (rw-opt #f)
       reconcile-peers-fn:       (reconcile-peers-fn #f)
       reconcile-status-fn:      (reconcile-status-fn #f))
  (cond
    ;; 1. Admit a single CRC32C-framed <= 256B Trace-JIT cartridge envelope
    ((and (string=? method "POST") (string=? path "/v1/emmu/gossip/trace-jit/admit"))
     (let ((j (%tj-parse-json body)))
       (if (not j)
         (%tj-json-resp #f 400 (hash ("error" "invalid-json-body")))
         (let ((tenant (rc-opt-exact-int j "tenant_domain" 1 0 +rc-max-u32+))
               (env-h  (if (hash-key? j "envelope") (hash-get j "envelope") j)))
           (cond
             ((or (eq? tenant 'invalid) (<= tenant 0))
              (%tj-json-resp #f 403 (hash ("error" "invalid-tenant-domain"))))
             ((and (procedure? fw-quarantined?) (fw-quarantined? tenant))
              (%tj-json-resp #f 403 (hash ("error" "tenant-firewall-quarantined"))))
             (else
              (let-values (((code ok? st)
                            (admit-trace-jit-gossip-wire-envelope!
                              env-h
                              trace-jit-opt: jit-opt
                              replay-window-opt: rw-opt)))
                (%tj-json-resp ok? code
                  (hash ("admitted" ok?)
                        ("status"   (symbol->string st)))))))))))

    ;; 2. Export promoted active Trace-JIT cartridges (`<= 256 B` each)
    ((and (string=? method "GET") (string=? path "/v1/emmu/gossip/trace-jit/export"))
     (let* ((j (if (fx> (string-length body) 0) (%tj-parse-json body) #f))
            (md (if (and j (exact-integer? (hash-get j "model_digest")))
                  (hash-get j "model_digest")
                  0)))
       (%tj-json-resp #t 200
         (export-trace-jit-gossip-wire-state
           model-digest: md
           trace-jit-opt: jit-opt))))

    ;; 3. Batch zero-authority Trace-JIT peer sync
    ((and (string=? method "POST") (string=? path "/v1/emmu/gossip/trace-jit/sync"))
     (let ((j (%tj-parse-json body)))
       (if (not j)
         (%tj-json-resp #f 400 (hash ("error" "invalid-json-body")))
         (let ((tenant (rc-opt-exact-int j "tenant_domain" 1 0 +rc-max-u32+)))
           (cond
             ((or (eq? tenant 'invalid) (<= tenant 0))
              (%tj-json-resp #f 403 (hash ("error" "invalid-tenant-domain"))))
             ((and (procedure? fw-quarantined?) (fw-quarantined? tenant))
              (%tj-json-resp #f 403 (hash ("error" "tenant-firewall-quarantined"))))
             (else
              (let ((res (sync-trace-jit-gossip-wire-batch!
                           j
                           trace-jit-opt: jit-opt
                           replay-window-opt: rw-opt)))
                (%tj-json-resp (eq? (hash-get res "ok") #t)
                               (if (eq? (hash-get res "ok") #t) 200 400)
                               res))))))))

    ;; 4. Concurrent multi-peer Byzantine partition-recovery reconciliation
    ((and (string=? method "POST") (string=? path "/v1/emmu/gossip/trace-jit/reconcile"))
     (let ((j (%tj-parse-json body)))
       (if (not j)
         (%tj-json-resp #f 400 (hash ("error" "invalid-json-body")))
         (let ((tenant (rc-opt-exact-int j "tenant_domain" 1 0 +rc-max-u32+)))
           (cond
             ((or (eq? tenant 'invalid) (<= tenant 0))
              (%tj-json-resp #f 403 (hash ("error" "invalid-tenant-domain"))))
             ((and (procedure? fw-quarantined?) (fw-quarantined? tenant))
              (%tj-json-resp #f 403 (hash ("error" "tenant-firewall-quarantined"))))
             (else
              (let-values (((peers perr) (parse-trace-jit-reconcile-peers (hash-get j "peers"))))
                (if perr
                  (%tj-json-resp #f 400 (hash ("error" perr)))
                  (let* ((has-to? (hash-key? j "timeout_sec"))
                         (raw-to  (and has-to? (hash-get j "timeout_sec")))
                         (to-ok?  (or (not has-to?)
                                      (and (real? raw-to)
                                           (> raw-to 0.0)
                                           (<= raw-to +trace-jit-reconcile-max-timeout-sec+))))
                         (eff-to  (if (and has-to? to-ok?) (exact->inexact raw-to) 3.0)))
                    (cond
                      ((not to-ok?)
                       (%tj-json-resp #f 400 (hash ("error" "invalid-timeout-sec"))))
                      ((not (procedure? reconcile-peers-fn))
                       (%tj-json-resp #f 503 (hash ("error" "reconcile-transport-unavailable"))))
                      (else
                       (let-values (((all-ok? rep) (reconcile-peers-fn peers eff-to)))
                         (%tj-json-resp (and all-ok? #t) 200 rep)))))))))))))

    ;; 5. Read-only anti-entropy supervisor health & bounded-backoff telemetry
    ((and (string=? method "GET") (string=? path "/v1/emmu/gossip/trace-jit/reconcile/status"))
     (if (not (procedure? reconcile-status-fn))
       (%tj-json-resp #f 503 (hash ("error" "reconcile-status-unavailable")))
       (%tj-json-resp #t 200 (reconcile-status-fn))))

    (else #f)))
