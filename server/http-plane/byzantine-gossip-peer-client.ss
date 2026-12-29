;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/byzantine-gossip-peer-client
;;; Feature:   Zero-Mutex Loopback/TCP HTTP/1.1 Peer Listener & Client for
;;;            Cross-Node Zero-Authority Super-Byzantine Capsule Gossip
;;;            (`48.01` & `01.04`).
;;;
;;; Provides:
;;;   - Independent byte-framed TCP/HTTP/1.1 peer listener wrapping a
;;;     `byzantine-capsule-mesh-node` + optional L0 FWHT pool via
;;;     `server/wire/http-framing.ss` (ephemeral `127.0.0.1:0` or explicit port,
;;;     fail-closed `408`/`413`/`400`/`503`).
;;;   - Pure-Scheme zero-mutex byte-accurate HTTP/1.1 peer client with explicit
;;;     socket read/write deadlines, bounded response header & body caps, and
;;;     deterministic socket teardown (`unwind-protect`).
;;;   - High-level cross-node replication workflows (`push-envelope!`,
;;;     `fetch-state`, `sync-from-remote!`, `push-state-to-remote!`,
;;;     `bidirectional-sync!`, `remote-frame!`, `remote-revoke!`,
;;;     `remote-metrics`) enforcing zero shared heap pointers and local 9-gate
;;;     re-verification on every socket hop.
;;;
;;; Security & Concurrency Invariants:
;;;   - Strictly ZERO raw OS mutexes, ZERO C/FFI imports, ZERO `Any`.
;;;   - Every inbound and outbound capsule traverses serialized UTF-8/JSON wire
;;;     bytes with Castagnoli `CRC32C` frame verification.
;;;   - Forged remote bitset words received over TCP/HTTP never poison the
;;;     receiving node's CRDT slab or L0 cache.

(import :std/sync/atomic
        :tao3k/kontinuum/server/wire/http-framing
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-trim str-strip-cr)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-lemma-capsule
                 +tier-c-cross-silicon-eps-milli+)
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-byzantine-capsule-mesh
        :tao3k/kontinuum/server/actor-protocol/features/bucket-zero-gossip/byzantine-gossip-plane
        :tao3k/kontinuum/server/http-plane/byzantine-gossip-wire-serving
        :tao3k/kontinuum/server/http-plane/trace-jit-gossip-wire
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-transport-open-tcp-client)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join! host-thread-spawn/name)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-close! host-port-read-subu8vector! host-port-write-subu8vector!))

(export
  +byzantine-gossip-peer-default-timeout-sec+
  +byzantine-gossip-peer-max-header-bytes+
  +byzantine-gossip-peer-max-response-bytes+
  (struct-out byzantine-gossip-peer-listener)
  start-byzantine-gossip-peer-listener!
  stop-byzantine-gossip-peer-listener!
  byzantine-gossip-peer-listener-stats
  byzantine-gossip-peer-close-fault-count
  reset-byzantine-gossip-peer-close-fault-count!
  byzantine-gossip-http-exchange
  byzantine-gossip-peer-remote-frame!
  byzantine-gossip-peer-push-envelope!
  byzantine-gossip-peer-fetch-state
  byzantine-gossip-peer-sync-from-remote!
  byzantine-gossip-peer-push-state-to-remote!
  byzantine-gossip-peer-bidirectional-sync!
  byzantine-gossip-peer-remote-revoke!
  byzantine-gossip-peer-remote-metrics
  byzantine-gossip-peer-push-trace-jit-frame!
  byzantine-gossip-peer-fetch-trace-jit!
  byzantine-gossip-peer-sync-trace-jit-from-remote!
  byzantine-gossip-peer-reconcile-trace-jit-ring!)

(def +byzantine-gossip-peer-default-timeout-sec+ 3.0)
(def +byzantine-gossip-peer-max-header-bytes+    16384)
(def +byzantine-gossip-peer-max-response-bytes+  (* 512 1024))

;; ============================================================================
;; 1. Independent TCP/HTTP/1.1 Peer Listener
;; ============================================================================

(defstruct byzantine-gossip-peer-listener
  (node-opt pool-opt server-handle port)
  final: #t)

;; Launch a dedicated byte-framed HTTP/1.1 peer listener bound to `127.0.0.1:port`
;; (pass `port: 0` for an OS-assigned ephemeral port). Dispatches exclusively to
;; `/v1/emmu/gossip/*` via `dispatch-byzantine-gossip-wire-route`, returning
;; fail-closed `404` for any unrecognized route.
(def (start-byzantine-gossip-peer-listener!
       node-opt: (node-opt #f)
       pool-opt: (pool-opt #f)
       trace-jit-opt: (trace-jit-opt #f)
       trace-jit-replay-window-opt: (trace-jit-rw-opt #f)
       firewall-quarantined?-fn: (fw-quarantined? #f)
       port: (port : :fixnum := 0)
       max-body-bytes: (max-body : :fixnum := +byzantine-gossip-peer-max-response-bytes+)
       read-timeout-sec: (rtimeout : :real := +byzantine-gossip-peer-default-timeout-sec+)
       max-conns: (max-conns : :fixnum := +default-rest-max-conns+))
  => byzantine-gossip-peer-listener
  (let* ((handler
           (lambda (method path body)
             (let ((vals (call-with-values
                           (lambda ()
                             (dispatch-byzantine-gossip-wire-route
                               method path body
                               firewall-quarantined?-fn: fw-quarantined?
                               node-opt: node-opt
                               pool-opt: pool-opt))
                           list)))
               (if (and (pair? vals) (eq? (car vals) #f) (null? (cdr vals)))
                 (let ((tj-vals (call-with-values
                                  (lambda ()
                                    (dispatch-trace-jit-gossip-wire-route
                                      method path body
                                      firewall-quarantined?-fn: fw-quarantined?
                                      trace-jit-opt: trace-jit-opt
                                      replay-window-opt: trace-jit-rw-opt
                                      reconcile-peers-fn:
                                        (lambda (peers timeout-sec)
                                          (byzantine-gossip-peer-reconcile-trace-jit-ring!
                                            peers
                                            trace-jit-opt: trace-jit-opt
                                            replay-window-opt: trace-jit-rw-opt
                                            timeout-sec: timeout-sec))))
                                  list)))
                   (if (and (pair? tj-vals) (eq? (car tj-vals) #f) (null? (cdr tj-vals)))
                     (make-http-error-response 404 'gossip-route-not-found)
                     (apply values tj-vals)))
                 (apply values vals)))))
         (sh (start-byte-framed-loopback-server!
               handler
               port
               max-body-bytes: max-body
               read-timeout-sec: rtimeout
               max-conns: max-conns
               preserve-query?: #f)))
    (make-byzantine-gossip-peer-listener node-opt pool-opt sh (vector-ref sh 1))))

(def (stop-byzantine-gossip-peer-listener! (lst : byzantine-gossip-peer-listener))
  => :void
  (let ((sh (byzantine-gossip-peer-listener-server-handle lst)))
    (when sh
      (stop-byte-framed-loopback-server! sh)))
  (void))

(def (byzantine-gossip-peer-listener-stats (lst : byzantine-gossip-peer-listener))
  (let ((sh (byzantine-gossip-peer-listener-server-handle lst)))
    (if sh (loopback-server-stats sh) (hash))))

;; ============================================================================
;; 2. Byte-Accurate Fail-Closed HTTP/1.1 Peer Client (Zero Raw Mutexes)
;; ============================================================================

(def (%peer-split-ch (s : :string) (ch : :char))
  (let ((n (string-length s)))
    (let lp ((i 0) (start 0) (acc '()))
      (cond
        ((fx>= i n) (reverse (cons (substring s start n) acc)))
        ((char=? (string-ref s i) ch)
         (lp (fx+ i 1) (fx+ i 1) (cons (substring s start i) acc)))
        (else (lp (fx+ i 1) start acc))))))

(def (%peer-read-header-bytes conn (max-hdr : :fixnum))
  (let ((buf (make-u8vector max-hdr 0)))
    (let lp ((i 0))
      (if (fx>= i max-hdr)
        'header-too-large
        (let ((b (read-u8 conn)))
          (cond
            ((eof-object? b)
             (if (fx= i 0) 'eof (subu8vector buf 0 i)))
            (else
             (u8vector-set! buf i b)
             (let ((n (fx+ i 1)))
               (cond
                 ((and (fx>= n 4)
                       (fx= (u8vector-ref buf (fx- n 4)) 13)
                       (fx= (u8vector-ref buf (fx- n 3)) 10)
                       (fx= (u8vector-ref buf (fx- n 2)) 13)
                       (fx= (u8vector-ref buf (fx- n 1)) 10))
                  (subu8vector buf 0 (fx- n 4)))
                 ((and (fx>= n 2)
                       (fx= (u8vector-ref buf (fx- n 2)) 10)
                       (fx= (u8vector-ref buf (fx- n 1)) 10))
                  (subu8vector buf 0 (fx- n 2)))
                 (else (lp n)))))))))))

(def (%peer-read-exact-bytes conn (n : :fixnum)) => :u8vector
  (let ((buf (make-u8vector n 0)))
    (let lp ((off 0))
      (if (fx>= off n)
        buf
        (let ((got (host-port-read-subu8vector! buf off n conn)))
          (if (or (not (integer? got)) (<= got 0))
            (subu8vector buf 0 off)
            (lp (fx+ off got))))))))

(def (%peer-read-until-eof conn (max-bytes : :fixnum))
  (let ((buf (make-u8vector max-bytes 0)))
    (let lp ((off 0))
      (if (fx>= off max-bytes)
        (let ((extra (read-u8 conn)))
          (if (eof-object? extra)
            (subu8vector buf 0 off)
            'body-too-large))
        (let ((got (host-port-read-subu8vector! buf off max-bytes conn)))
          (if (or (not (integer? got)) (<= got 0))
            (subu8vector buf 0 off)
            (lp (fx+ off got))))))))

(def (%peer-parse-response-headers (hstr : :string))
  (let ((lines (map str-strip-cr (%peer-split-ch hstr #\newline))))
    (if (null? lines)
      (values #f #f 'malformed-status-line)
      (let ((status-parts (%peer-split-ch (car lines) #\space)))
        (if (< (length status-parts) 2)
          (values #f #f 'malformed-status-line)
          (let ((code (string->number (cadr status-parts))))
            (if (not (and (fixnum? code) (fx>= code 100) (fx<= code 599)))
              (values #f #f 'invalid-status-code)
              (let ((clen #f)
                    (bad-cl? #f))
                (for-each
                  (lambda (ln)
                    (let ((colon (let lp ((i 0) (n (string-length ln)))
                                   (cond ((fx>= i n) #f)
                                         ((char=? (string-ref ln i) #\:) i)
                                         (else (lp (fx+ i 1) n))))))
                      (when colon
                        (let ((kn (string-downcase (substring ln 0 colon)))
                              (kv (str-trim (substring ln (fx+ colon 1) (string-length ln)))))
                          (when (string=? kn "content-length")
                            (let ((v (string->number kv)))
                              (if (and (fixnum? v) (fx>= v 0))
                                (set! clen v)
                                (set! bad-cl? #t))))))))
                  (cdr lines))
                (if bad-cl?
                  (values #f #f 'invalid-content-length)
                  (values code clen #f))))))))))

;; Execute a single fail-closed HTTP/1.1 request against `host:port`.
;; Returns `(values status-code-or-0 parsed-json-hash-or-#f raw-body-or-error-string)`.
(def (%peer-format-exception e)
  => :string
  (let ((msg (and (error-exception? e) (error-exception-message e))))
    (if (and (string? msg) (fx> (string-length msg) 0))
      (:- msg :string)
      (:- (str-trim (call-with-output-string (lambda (p) (display-exception e p)))) :string))))

(def (byzantine-gossip-http-exchange
       (host : :string)
       (port : :fixnum)
       (method : :string)
       (path : :string)
       body: (body : :string := "")
       timeout-sec: (timeout-sec : :real := +byzantine-gossip-peer-default-timeout-sec+)
       max-response-bytes: (max-resp : :fixnum := +byzantine-gossip-peer-max-response-bytes+))
  (with-catch
    (lambda (e)
      (values 0 #f (string-append "transport-error:" (%peer-format-exception e))))
    (lambda ()
      (let* ((body-u8 (string->bytes body))
             (req-str (string-append
                        method " " path " HTTP/1.1\r\n"
                        "Host: " host ":" (number->string port) "\r\n"
                        "Content-Type: application/json\r\n"
                        "Content-Length: " (number->string (u8vector-length body-u8)) "\r\n"
                        "Connection: close\r\n\r\n"))
             (req-u8  (string->bytes req-str))
             (timed-out? (make-atomic-fxbox 0))
             (conn (host-transport-open-tcp-client (list server-address: host
                                          port-number: port))))
        (unwind-protect
          (begin
            (when (and (real? timeout-sec) (> timeout-sec 0))
              (input-port-timeout-set!  conn timeout-sec (lambda () (atomic-fxbox-set! timed-out? 1 (memory-order release)) #f))
              (output-port-timeout-set! conn timeout-sec (lambda () (atomic-fxbox-set! timed-out? 1 (memory-order release)) #f)))
            (host-port-write-subu8vector! req-u8 0 (u8vector-length req-u8) conn)
            (when (> (u8vector-length body-u8) 0)
              (host-port-write-subu8vector! body-u8 0 (u8vector-length body-u8) conn))
            (force-output conn)
            (if (fx= (atomic-fxbox-ref timed-out? (memory-order acquire)) 1)
              (values 0 #f "write-timeout")
              (let ((hdr-u8 (%peer-read-header-bytes conn +byzantine-gossip-peer-max-header-bytes+)))
                (cond
                  ((fx= (atomic-fxbox-ref timed-out? (memory-order acquire)) 1)
                   (values 0 #f "read-timeout"))
                  ((symbol? hdr-u8)
                   (values 0 #f (symbol->string hdr-u8)))
                  (else
                   (let-values (((code clen herr)
                                 (%peer-parse-response-headers (bytes->string hdr-u8))))
                     (cond
                       (herr
                        (values 0 #f (symbol->string herr)))
                       ((and clen (fx> clen max-resp))
                        (values 0 #f "response-too-large"))
                       (else
                        (let ((raw-u8 (if clen
                                        (if (fx> clen 0)
                                          (%peer-read-exact-bytes conn clen)
                                          #u8())
                                        (%peer-read-until-eof conn max-resp))))
                          (cond
                            ((fx= (atomic-fxbox-ref timed-out? (memory-order acquire)) 1)
                             (values 0 #f "body-read-timeout"))
                            ((eq? raw-u8 'body-too-large)
                             (values 0 #f "response-too-large"))
                            ((and clen (fx< (u8vector-length raw-u8) clen))
                             (values 0 #f "truncated-response-body"))
                            (else
                             (let ((raw-str (bytes->string raw-u8)))
                               (if (fx= (string-length raw-str) 0)
                                 (values code #f raw-str)
                                 (with-catch
                                   (lambda (je)
                                     (values code #f
                                             (string-append "invalid-json-response:"
                                                            (%peer-format-exception je))))
                                   (lambda ()
                                     (let ((parsed (tl-parse-json raw-str)))
                                       (if (hash-table? parsed)
                                         (values code parsed raw-str)
                                         (values code #f
                                                 (string-append "non-object-json-response:" raw-str)))))))))))))))))))
          (with-catch
            (lambda (_ce)
              (atomic-fxbox-fetch-add! %byzantine-peer-close-faults-box 1 (memory-order relaxed))
              (void))
            (lambda () (host-port-close! conn))))))))

;; ============================================================================
;; 3. High-Level Cross-Node Byzantine Gossip Replication Operations
;; ============================================================================

(def %byzantine-peer-close-faults-box (make-atomic-fxbox 0))

(def (byzantine-gossip-peer-close-fault-count) => :fixnum
  (:- (atomic-fxbox-ref %byzantine-peer-close-faults-box (memory-order acquire)) :fixnum))

(def (reset-byzantine-gossip-peer-close-fault-count!) => :void
  (atomic-fxbox-set! %byzantine-peer-close-faults-box 0 (memory-order release))
  (void))

;; Start a fresh 120Hz verification frame on a remote peer over HTTP/1.1.
(def (byzantine-gossip-peer-remote-frame!
       (host : :string)
       (port : :fixnum)
       fg-slice-us: (fg-slice-us : :fixnum := 1200)
       timeout-sec: (timeout-sec : :real := +byzantine-gossip-peer-default-timeout-sec+))
  (byzantine-gossip-http-exchange
    host port "POST" "/v1/emmu/gossip/frame"
    body: (tl-to-json (hash ("fg_slice_us" fg-slice-us)))
    timeout-sec: timeout-sec))

;; Push a single `byzantine-capsule-gossip-envelope` to a remote peer via
;; `POST /v1/emmu/gossip/admit` (serialized wire JSON + CRC32C).
(def (byzantine-gossip-peer-push-envelope!
       (host : :string)
       (port : :fixnum)
       (env : byzantine-capsule-gossip-envelope)
       tenant-domain: (tenant : :fixnum := 1)
       local-logit-milli: (loc-log : :fixnum := 18412)
       local-lineage-epoch: (loc-ep : :fixnum := 1)
       eps-hw-milli: (eps-hw : :fixnum := +tier-c-cross-silicon-eps-milli+)
       timeout-sec: (timeout-sec : :real := +byzantine-gossip-peer-default-timeout-sec+))
  (let ((req-ht (hash ("tenant_domain" tenant)
                      ("local_logit_milli" loc-log)
                      ("local_lineage_epoch" loc-ep)
                      ("eps_hw_milli" eps-hw)
                      ("envelope" (byzantine-gossip-envelope->wire-hash env)))))
    (byzantine-gossip-http-exchange
      host port "POST" "/v1/emmu/gossip/admit"
      body: (tl-to-json req-ht)
      timeout-sec: timeout-sec)))

;; Fetch a remote peer's portable CRDT bitset + verified wire envelopes via
;; `GET /v1/emmu/gossip/state`.
(def (byzantine-gossip-peer-fetch-state
       (host : :string)
       (port : :fixnum)
       timeout-sec: (timeout-sec : :real := +byzantine-gossip-peer-default-timeout-sec+))
  (byzantine-gossip-http-exchange
    host port "GET" "/v1/emmu/gossip/state"
    timeout-sec: timeout-sec))

;; Pull remote peer state over TCP/HTTP and locally re-verify & join every
;; capsule into `node-opt` / `pool-opt` (strictly ignoring unbacked phantom bits).
(def (byzantine-gossip-peer-sync-from-remote!
       (host : :string)
       (port : :fixnum)
       node-opt: (node-opt #f)
       pool-opt: (pool-opt #f)
       local-logit-milli: (loc-log : :fixnum := 18412)
       local-lineage-epoch: (loc-ep : :fixnum := 1)
       eps-hw-milli: (eps-hw : :fixnum := +tier-c-cross-silicon-eps-milli+)
       timeout-sec: (timeout-sec : :real := +byzantine-gossip-peer-default-timeout-sec+))
  (let-values (((code parsed raw)
                (byzantine-gossip-peer-fetch-state host port timeout-sec: timeout-sec)))
    (if (and (fx= code 200) (hash-table? parsed))
      (let ((report (sync-server-byzantine-gossip-wire-state!
                      parsed
                      node-opt: node-opt
                      pool-opt: pool-opt
                      local-logit-milli: loc-log
                      local-lineage-epoch: loc-ep
                      eps-hw-milli: eps-hw)))
        (values (eq? (hash-get report "ok") #t) code report))
      (values #f code
              (hash ("ok" #f)
                    ("error" "remote-state-fetch-failed")
                    ("http_status" code)
                    ("detail" raw))))))

;; Push local node's portable wire state over TCP/HTTP to a remote peer's
;; `POST /v1/emmu/gossip/sync` endpoint.
(def (byzantine-gossip-peer-push-state-to-remote!
       (host : :string)
       (port : :fixnum)
       node-opt: (node-opt #f)
       tenant-domain: (tenant : :fixnum := 1)
       local-logit-milli: (loc-log : :fixnum := 18412)
       local-lineage-epoch: (loc-ep : :fixnum := 1)
       eps-hw-milli: (eps-hw : :fixnum := +tier-c-cross-silicon-eps-milli+)
       timeout-sec: (timeout-sec : :real := +byzantine-gossip-peer-default-timeout-sec+))
  (let* ((st-ht (export-server-byzantine-gossip-state-hash node-opt: node-opt)))
    (hash-put! st-ht "tenant_domain" tenant)
    (hash-put! st-ht "local_logit_milli" loc-log)
    (hash-put! st-ht "local_lineage_epoch" loc-ep)
    (hash-put! st-ht "eps_hw_milli" eps-hw)
    (let-values (((code parsed raw)
                  (byzantine-gossip-http-exchange
                    host port "POST" "/v1/emmu/gossip/sync"
                    body: (tl-to-json st-ht)
                    timeout-sec: timeout-sec)))
      (if (and (fx= code 200) (hash-table? parsed))
        (values (eq? (hash-get parsed "ok") #t) code parsed)
        (values #f code
                (hash ("ok" #f)
                      ("error" "remote-sync-push-failed")
                      ("http_status" code)
                      ("detail" raw)))))))

;; Symmetric pull + push CRDT join-semilattice synchronization between
;; local `node-opt`/`pool-opt` and remote peer `host:port` over live TCP/HTTP.
(def (byzantine-gossip-peer-bidirectional-sync!
       (host : :string)
       (port : :fixnum)
       node-opt: (node-opt #f)
       pool-opt: (pool-opt #f)
       tenant-domain: (tenant : :fixnum := 1)
       local-logit-milli: (loc-log : :fixnum := 18412)
       local-lineage-epoch: (loc-ep : :fixnum := 1)
       eps-hw-milli: (eps-hw : :fixnum := +tier-c-cross-silicon-eps-milli+)
       timeout-sec: (timeout-sec : :real := +byzantine-gossip-peer-default-timeout-sec+))
  (let-values (((pull-ok? pull-code pull-rep)
                (byzantine-gossip-peer-sync-from-remote!
                  host port
                  node-opt: node-opt
                  pool-opt: pool-opt
                  local-logit-milli: loc-log
                  local-lineage-epoch: loc-ep
                  eps-hw-milli: eps-hw
                  timeout-sec: timeout-sec)))
    (let-values (((push-ok? push-code push-rep)
                  (byzantine-gossip-peer-push-state-to-remote!
                    host port
                    node-opt: node-opt
                    tenant-domain: tenant
                    local-logit-milli: loc-log
                    local-lineage-epoch: loc-ep
                    eps-hw-milli: eps-hw
                    timeout-sec: timeout-sec)))
      (values (and pull-ok? push-ok?)
              (hash ("pull_ok" pull-ok?)
                    ("pull_status" pull-code)
                    ("pull_report" pull-rep)
                    ("push_ok" push-ok?)
                    ("push_status" push-code)
                    ("push_report" push-rep))))))

;; Trigger coupled 44-bit revocation epoch bump + causal-cone purge on a remote peer.
(def (byzantine-gossip-peer-remote-revoke!
       (host : :string)
       (port : :fixnum)
       tenant-domain: (tenant : :fixnum := 1)
       dirty-cone-mask: (mask : :fixnum := #b1111)
       purge-bitset?: (purge? : :boolean := #t)
       timeout-sec: (timeout-sec : :real := +byzantine-gossip-peer-default-timeout-sec+))
  (byzantine-gossip-http-exchange
    host port "POST" "/v1/emmu/gossip/revoke"
    body: (tl-to-json (hash ("tenant_domain" tenant)
                            ("dirty_cone_mask" mask)
                            ("purge_bitset" purge?)))
    timeout-sec: timeout-sec))

;; Fetch 128B `still`-slab gossip telemetry from a remote peer.
(def (byzantine-gossip-peer-remote-metrics
       (host : :string)
       (port : :fixnum)
       timeout-sec: (timeout-sec : :real := +byzantine-gossip-peer-default-timeout-sec+))
  (byzantine-gossip-http-exchange
    host port "GET" "/v1/emmu/gossip/metrics"
    timeout-sec: timeout-sec))

;; ============================================================================
;; 4. Cross-Node Trace-JIT Relocatable Cartridge Gossip (`<= 256 B` over TCP)
;; ============================================================================

;; Push a single `<= 256 B` Trace-JIT gossip frame (CRC32C-framed JSON) to a
;; remote peer via `POST /v1/emmu/gossip/trace-jit/admit`.
(def (byzantine-gossip-peer-push-trace-jit-frame!
       (host : :string)
       (port : :fixnum)
       (model-digest : :integer)
       (frame-u8 : :u8vector)
       tenant-domain: (tenant : :fixnum := 1)
       timeout-sec: (timeout-sec : :real := +byzantine-gossip-peer-default-timeout-sec+))
  (let ((req-ht (hash ("tenant_domain" tenant)
                      ("envelope" (trace-jit-gossip-frame->wire-hash model-digest frame-u8)))))
    (byzantine-gossip-http-exchange
      host port "POST" "/v1/emmu/gossip/trace-jit/admit"
      body: (tl-to-json req-ht)
      timeout-sec: timeout-sec)))

;; Fetch promoted `<= 256 B` Trace-JIT cartridges from a remote peer via
;; `GET /v1/emmu/gossip/trace-jit/export`.
(def (byzantine-gossip-peer-fetch-trace-jit!
       (host : :string)
       (port : :fixnum)
       timeout-sec: (timeout-sec : :real := +byzantine-gossip-peer-default-timeout-sec+))
  (byzantine-gossip-http-exchange
    host port "GET" "/v1/emmu/gossip/trace-jit/export"
    timeout-sec: timeout-sec))

;; Pull promoted Trace-JIT cartridges over TCP/HTTP from a remote peer and admit
;; them locally with full CRC32C + FNV-63 seal + model-fp + min-k verification.
(def (byzantine-gossip-peer-sync-trace-jit-from-remote!
       (host : :string)
       (port : :fixnum)
       trace-jit-opt: (jit-opt #f)
       replay-window-opt: (rw-opt #f)
       timeout-sec: (timeout-sec : :real := +byzantine-gossip-peer-default-timeout-sec+))
  (let-values (((code parsed raw)
                (byzantine-gossip-peer-fetch-trace-jit! host port timeout-sec: timeout-sec)))
    (if (and (fx= code 200) (hash-table? parsed))
      (let ((rep (sync-trace-jit-gossip-wire-batch!
                   parsed
                   trace-jit-opt: jit-opt
                   replay-window-opt: rw-opt)))
        (values (eq? (hash-get rep "ok") #t) code rep))
      (values #f code
              (hash ("ok" #f)
                    ("error" "remote-trace-jit-fetch-failed")
                    ("http_status" code)
                    ("detail" raw))))))

;; Concurrent multi-peer Byzantine Trace-JIT mesh partition-recovery reconciler.
;; Fetches concurrently across all `(host . port)` peers with bounded socket
;; deadlines, then deterministically verifies and admits every envelope locally
;; through CRC32C + replay-window + FNV-63 seal + model-fp + min-k gates
;; (Lean 4 Theorems 33 & 34). Zero OS mutexes, zero silent error swallowing.
(def (byzantine-gossip-peer-reconcile-trace-jit-ring!
       (peers : :list)
       trace-jit-opt: (jit-opt #f)
       replay-window-opt: (rw-opt #f)
       timeout-sec: (timeout-sec : :real := +byzantine-gossip-peer-default-timeout-sec+))
  (let* ((threads
           (map (lambda (p)
                  (let ((host (:- (car p) :string))
                        (port (:- (cdr p) :fixnum)))
                    (cons p
                          (host-thread-spawn/name 'trace-jit-peer-reconcile-fetch
                            (lambda ()
                              (with-catch
                                (lambda (e)
                                  (vector host port 0 #f (%peer-format-exception e)))
                                (lambda ()
                                  (let-values (((code parsed raw)
                                                (byzantine-gossip-peer-fetch-trace-jit!
                                                  host port timeout-sec: timeout-sec)))
                                    (vector host port code parsed raw)))))))))
                peers))
         (fetched
           (map (lambda (pt)
                  (let ((host (:- (caar pt) :string))
                        (port (:- (cdar pt) :fixnum)))
                    (with-catch
                      (lambda (e)
                        (vector host port 0 #f (%peer-format-exception e)))
                      (lambda () (host-thread-join! (cdr pt))))))
                threads)))
    (let lp ((xs fetched)
             (healthy 0) (failed 0)
             (processed 0) (admitted 0) (replays 0) (rejected 0) (malformed 0)
             (errs '()) (reps '()))
      (if (null? xs)
        (let ((all-ok? (fx= failed 0)))
          (values all-ok?
                  (hash ("ok"            all-ok?)
                        ("peers_total"   (fx+ healthy failed))
                        ("peers_healthy" healthy)
                        ("peers_failed"  failed)
                        ("processed"     processed)
                        ("admitted"      admitted)
                        ("replays"       replays)
                        ("rejected"      rejected)
                        ("malformed"     malformed)
                        ("peer_errors"   (reverse errs))
                        ("peer_reports"  (reverse reps)))))
        (let* ((f      (car xs))
               (host   (vector-ref f 0))
               (port   (vector-ref f 1))
               (code   (vector-ref f 2))
               (parsed (vector-ref f 3))
               (raw    (vector-ref f 4)))
          (if (and (fx= code 200) (hash-table? parsed) (list? (hash-get parsed "envelopes")))
            (let* ((rep (sync-trace-jit-gossip-wire-batch!
                          parsed
                          trace-jit-opt: jit-opt
                          replay-window-opt: rw-opt))
                   (p-proc (:- (hash-get rep "processed") :fixnum))
                   (p-adm  (:- (hash-get rep "admitted") :fixnum))
                   (p-rep  (:- (hash-get rep "replays") :fixnum))
                   (p-rej  (:- (hash-get rep "rejected") :fixnum))
                   (p-mal  (:- (hash-get rep "malformed") :fixnum)))
              (lp (cdr xs)
                  (fx+ healthy 1) failed
                  (fx+ processed p-proc)
                  (fx+ admitted p-adm)
                  (fx+ replays p-rep)
                  (fx+ rejected p-rej)
                  (fx+ malformed p-mal)
                  errs
                  (cons (hash ("host"      host)
                              ("port"      port)
                              ("ok"        #t)
                              ("processed" p-proc)
                              ("admitted"  p-adm)
                              ("replays"   p-rep)
                              ("rejected"  p-rej)
                              ("malformed" p-mal))
                        reps)))
            (let ((err-rec (hash ("host"        host)
                                 ("port"        port)
                                 ("http_status" code)
                                 ("error"       (if (fx= code 200)
                                                  "peer-missing-envelopes-array"
                                                  "peer-trace-jit-fetch-failed"))
                                 ("detail"      (if (string? raw) raw "")))))
              (lp (cdr xs)
                  healthy (fx+ failed 1)
                  processed admitted replays rejected malformed
                  (cons err-rec errs)
                  (cons (hash ("host"        host)
                              ("port"        port)
                              ("ok"          #f)
                              ("http_status" code))
                        reps)))))))))
