;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: JSON-Proto Cluster Router Policy Contract & Lightweight
;;; HTTP/1.1 Backend Client Utilities
;;; (`server/http-plane/features/cluster-gateway/cluster-router-policy.ss`, `REQ-IDWR-95`).
;;;
;;; Zero `:clan/poo/type` bloat — uses `profiles/inference/json-proto-codec.ss` + `:clan/poo/object`
;;; and Gambit's built-in `open-tcp-client` only.

(export ClusterRouterPolicyContract
        ClusterRouterPolicyBase.
        cluster-router-policy-default
        cluster-router-policy-load-file
        cluster-router-policy-load-datum
        cluster-router-policy->json
        cluster-router-policy-coherent?
        +hop-by-hop-header-set+
        router-aref
        router-strip-cr
        router-trim-ws
        router-parse-backend-spec
        router-parse-http-status
        router-read-all-string
        router-read-http-headers
        router-header-ref
        router-format-http-request
        router-backend-http-request
        router-parse-req-method-path
        router-filter-proxy-headers
        router-member-int?
        cluster-router-policy-fault-count reset-cluster-router-policy-fault-count!)

(import (only-in :clan/poo/object .def .o .ref .slot? .+ .call .@ object? force-object)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-trim str-strip-cr)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/controlplane-protocol-base
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-transport-open-tcp-client)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-default-loopback-address host-port-close!)
        :std/sync/atomic)

(def *cluster-router-policy-fault-count* (make-atomic-fxbox 0))
(def (cluster-router-policy-fault-count) (atomic-fxbox-ref *cluster-router-policy-fault-count* (memory-order acquire)))
(def (reset-cluster-router-policy-fault-count!) (atomic-fxbox-set! *cluster-router-policy-fault-count* 0 (memory-order release)) (void))
(def (%cluster-router-policy-record-fault-false! _e) (atomic-fxbox-fetch-add! *cluster-router-policy-fault-count* 1 (memory-order relaxed)) #f)

;; Zero-alloc single-pass CR/LF/control/whitespace scanner for HTTP header & host safety.
(def (%http-token-safe? s) => :boolean
  (if (not (string? s))
    #f
    (let ((n (string-length s)))
      (if (fx= n 0)
        #f
        (if (let lp ((i 0))
              (if (fx>= i n)
                #t
                (let ((c (char->integer (string-ref s i))))
                  (and (fx> c 32) (fx< c 127) (lp (fx+ i 1))))))
          #t #f)))))

(def (%http-path-safe? s) => :boolean
  (and (%http-token-safe? s)
       (char=? (string-ref s 0) #\/)))

;; Zero-alloc ASCII case-insensitive equality (`b` is expected lower-case or mixed).
(def (%ascii-ci=? (a : :string) (b : :string)) => :boolean
  (let ((n (string-length a)))
    (if (not (fx= n (string-length b)))
      #f
      (if (let lp ((i 0))
            (if (fx>= i n)
              #t
              (let* ((ca (char->integer (string-ref a i)))
                     (cb (char->integer (string-ref b i)))
                     (la (if (and (fx>= ca 65) (fx<= ca 90)) (fx+ ca 32) ca))
                     (lb (if (and (fx>= cb 65) (fx<= cb 90)) (fx+ cb 32) cb)))
                (and (fx= la lb) (lp (fx+ i 1))))))
        #t #f))))

;; Zero-alloc pure-fixnum decimal integer parser for bounded HTTP status / TCP ports.
;; Returns parsed non-negative fixnum or `#f` on any non-digit / overflow / empty slice.
(def (%parse-ascii-uint (s : :string) (start : :fixnum) (end : :fixnum) (max-val : :fixnum))
  (if (or (fx< start 0) (fx> end (string-length s)) (fx>= start end))
    #f
    (let lp ((i start) (acc 0))
      (if (fx>= i end)
        acc
        (let ((d (fx- (char->integer (string-ref s i)) 48)))
          (if (or (fx< d 0) (fx> d 9))
            #f
            (let ((nxt (fx+ (fx* acc 10) d)))
              (if (fx> nxt max-val)
                #f
                (lp (fx+ i 1) nxt)))))))))

;; Load-time immutable O(1) hop-by-hop proxy header table (zero runtime mutation).
(def +hop-by-hop-header-set+
  (let ((ht (make-hash-table)))
    (hash-put! ht "content-length" #t)
    (hash-put! ht "connection" #t)
    (hash-put! ht "transfer-encoding" #t)
    (hash-put! ht "content-type" #t)
    ht))

(def (%hop-by-hop-header? (name : :string)) => :boolean
  (let ((n (string-length name)))
    ;; Fast length filter rejects >90% of headers in O(1) with ZERO allocation!
    (cond
     ((fx= n 10) (%ascii-ci=? name "connection"))
     ((fx= n 12) (%ascii-ci=? name "content-type"))
     ((fx= n 14) (%ascii-ci=? name "content-length"))
     ((fx= n 17) (%ascii-ci=? name "transfer-encoding"))
     (else #f))))

(def +routing-strategy-set+
  (let ((ht (make-hash-table)))
    (hash-put! ht "cache-affinity-load-aware" #t)
    (hash-put! ht "prefix-affinity-strict" #t)
    (hash-put! ht "least-inflight" #t)
    ht))

(def RoutingStrategyType
  (Union (Exactly "cache-affinity-load-aware")
         (Exactly "prefix-affinity-strict")
         (Exactly "least-inflight")))

(def ClusterRouterPolicyContract
  (Record
    policy-id:                   [String              default: "kontinuum-epp-cluster-router-v1"]
    extends:                     [String              default: "kubernetes-gie-epp-v1"]
    standard-family:             [String              default: "kubernetes-gie-epp"]
    routing-strategy:            [RoutingStrategyType default: "cache-affinity-load-aware"]
    probe-endpoint:              [String              default: "/v1/routing/cache-affinity"]
    health-endpoint:             [String              default: "/readyz"]
    protocol-discovery-endpoint: [String              default: "/v1/protocols"]
    same-model-weight:           [Real                default: 1.0]
    spectral-bridge-weight:      [Real                default: 0.85]
    inflight-penalty:            [Real                default: 0.1]
    failover-on-status:          [(List Integer)      default: '(503 502 504)]
    max-failover-attempts:       [Integer             default: 2]
    forward-auth-header:         [Bool                default: #t]
    sticky-header:               [String              default: "X-Cache-Affinity-Key"]
    routed-node-header:          [String              default: "X-Routed-Node-ID"]
    failover-header:             [String              default: "X-Router-Failover"]
    routing-reason-header:       [String              default: "X-Router-Decision"]
    emmu-native-only:            [(Exactly #t)        default: #t]))

(def (%valid-http-status-list? xs) => :boolean
  (if (let lp ((cur xs))
        (cond
         ((null? cur) #t)
         ((pair? cur)
          (let ((c (car cur)))
            (and (fixnum? c) (fx>= c 100) (fx<= c 599) (lp (cdr cur)))))
         (else #f)))
    #t #f))

(def (%slot-or obj slot dflt)
  (if (.slot? obj slot) (.ref obj slot) dflt))

;; Full cross-field semantic admissibility validator for a ClusterRouterPolicy POO object.
(def (cluster-router-policy-coherent? policy) => :boolean
  (if (not (object? policy))
    #f
    (let ((pid   (%slot-or policy 'policy-id ""))
          (strat (%slot-or policy 'routing-strategy ""))
          (pe    (%slot-or policy 'probe-endpoint ""))
          (he    (%slot-or policy 'health-endpoint ""))
          (pde   (%slot-or policy 'protocol-discovery-endpoint ""))
          (smw   (%slot-or policy 'same-model-weight -1.0))
          (sbw   (%slot-or policy 'spectral-bridge-weight -1.0))
          (infp  (%slot-or policy 'inflight-penalty -1.0))
          (fst   (%slot-or policy 'failover-on-status 'bad))
          (mfa   (%slot-or policy 'max-failover-attempts -1))
          (sh    (%slot-or policy 'sticky-header ""))
          (rnh   (%slot-or policy 'routed-node-header ""))
          (fh    (%slot-or policy 'failover-header ""))
          (rrh   (%slot-or policy 'routing-reason-header ""))
          (en    (%slot-or policy 'emmu-native-only #f)))
      (and (%http-token-safe? pid)
           (string? strat) (if (hash-get +routing-strategy-set+ strat) #t #f)
           (%http-path-safe? pe)
           (%http-path-safe? he)
           (%http-path-safe? pde)
           (real? smw) (finite? smw) (>= smw 0.0)
           (real? sbw) (finite? sbw) (>= sbw 0.0)
           (real? infp) (finite? infp) (>= infp 0.0)
           (%valid-http-status-list? fst)
           (fixnum? mfa) (fx>= mfa 0) (fx<= mfa 16)
           (%http-token-safe? sh)
           (%http-token-safe? rnh)
           (%http-token-safe? fh)
           (%http-token-safe? rrh)
           (eq? en #t)))))

;; True `object` incremental inheritance derived from `Record` defaults (zero field duplication!).
(def ClusterRouterPolicyBase.
  (.+ (record-defaults ClusterRouterPolicyContract)
      (.o policy-id: "kontinuum-epp-cluster-router-base"
          extends:   "")))

(.def (ClusterRouterPolicy. self [ControlPlaneProtocolBase.])
  role:          'cluster-router-policy
  contract:      ClusterRouterPolicyContract
  base-proto:    ClusterRouterPolicyBase.
  default-layer: (json-proto ClusterRouterPolicyContract "./protocols/cluster-router-policy.json")
  id-slot:       'policy-id)

(for-each force-object (list ClusterRouterPolicyBase. ClusterRouterPolicy.))

(def (cluster-router-policy-default)
  (.call ClusterRouterPolicy. default-proto))

(def (cluster-router-policy-load-file path (base #f))
  (let ((p (.call ClusterRouterPolicy. load-file path base)))
    (unless (cluster-router-policy-coherent? p)
      (error "cluster-router-policy-load-file: incoherent cluster router policy" path))
    p))

(def (cluster-router-policy-load-datum datum (base #f) source: (src "<inline>"))
  (let ((p (.call ClusterRouterPolicy. load-datum datum base src)))
    (unless (cluster-router-policy-coherent? p)
      (error "cluster-router-policy-load-datum: incoherent cluster router policy" src))
    p))

(def (cluster-router-policy->json policy)
  (.call ClusterRouterPolicy. ->json policy))

(def (router-aref a k dflt)
  (let ((p (assoc k a))) (if p (cdr p) dflt)))

(def (router-strip-cr s) (str-strip-cr s))

(def (router-trim-ws s) (str-trim s))

(def (%validate-backend-host-port! host port spec)
  (unless (%http-token-safe? host)
    (error "cluster-router-policy: invalid backend host" host spec))
  (unless (and (fixnum? port) (fx>= port 1) (fx<= port 65535))
    (error "cluster-router-policy: invalid backend port (must be 1..65535)" port spec)))

(def (router-parse-backend-spec spec idx)
  (unless (and (fixnum? idx) (fx>= idx 0))
    (error "cluster-router-policy: backend idx must be a non-negative fixnum" idx))
  (cond
   ((pair? spec)
    (let ((host (car spec)) (port (cdr spec)))
      (%validate-backend-host-port! host port spec)
      `((idx . ,idx) (host . ,host) (port . ,port)
        (url . ,(string-append "http://" host ":" (number->string port))))))
   ((string? spec)
    (let* ((s0   (router-trim-ws spec))
           (s1   (cond
                  ((string-prefix? "http://" s0)
                   (substring s0 7 (string-length s0)))
                  ((string-prefix? "https://" s0)
                   (substring s0 8 (string-length s0)))
                  (else s0)))
           (sl   (http-str-find-sub s1 "/" 0))
           (hp   (if sl (substring s1 0 sl) s1))
           (col  (http-str-find-sub hp ":" 0))
           (host (if col (substring hp 0 col) hp))
           (port (if col
                   (let ((p (%parse-ascii-uint hp (fx+ col 1) (string-length hp) 65535)))
                     (or p (error "cluster-router-policy: invalid explicit backend port" spec)))
                   80)))
      (%validate-backend-host-port! host port spec)
      `((idx . ,idx) (host . ,host) (port . ,port)
        (url . ,(string-append "http://" host ":" (number->string port))))))
   (else (error "cluster-router-policy: invalid backend spec" spec))))

;; Zero-alloc pure-fixnum HTTP status parser: rejects non-3-digit / non-HTTP codes fail-closed.
(def (router-parse-http-status line)
  (if (not (string? line))
    (cons 502 "502 Bad Gateway")
    (let* ((clean (router-strip-cr line))
           (sp1   (http-str-find-sub clean " " 0)))
      (if (not sp1)
        (cons 502 "502 Bad Gateway")
        (let* ((n     (string-length clean))
               (start (fx+ sp1 1))
               (sp2   (http-str-find-sub clean " " start))
               (cend  (if sp2 sp2 n))
               (code  (and (fx= (fx- cend start) 3)
                           (%parse-ascii-uint clean start cend 599))))
          (if (and code (fx>= code 100))
            (cons code (substring clean start n))
            (cons 502 "502 Bad Gateway")))))))

(def (router-read-all-string port)
  (let ((out (open-output-string)))
    (let ((line (read-line port #f)))
      (when (string? line) (display line out)))
    (get-output-string out)))

(def (router-read-http-headers port)
  (let lp ((acc '()))
    (let ((line (read-line port)))
      (if (or (eof-object? line) (string=? line "") (string=? line "\r"))
        (reverse acc)
        (let* ((clean (router-strip-cr line))
               (col   (http-str-find-sub clean ":" 0)))
          (if col
            (lp (cons (cons (router-trim-ws (substring clean 0 col))
                            (router-trim-ws (substring clean (fx+ col 1) (string-length clean))))
                      acc))
            (lp acc)))))))

;; Zero-alloc case-insensitive header lookup (eliminates per-header string-downcase).
(def (router-header-ref hdrs name-lower dflt)
  (let lp ((xs hdrs))
    (cond ((null? xs) dflt)
          ((%ascii-ci=? (caar xs) name-lower) (cdar xs))
          (else (lp (cdr xs))))))

;; Pure zero-I/O HTTP/1.1 request wire formatter (shared by live TCP transport and conformance).
(def (router-format-http-request method path host port body bearer-tok) => :string
  (let ((blen (u8vector-length (string->utf8 body))))
    (string-append method " " path " HTTP/1.1\r\n"
                   "Host: " host ":" (number->string port) "\r\n"
                   (if (and (string? bearer-tok) (fx> (string-length bearer-tok) 0))
                     (string-append "Authorization: Bearer " bearer-tok "\r\n")
                     "")
                   (if (fx> blen 0)
                     (string-append "Content-Type: application/json\r\n"
                                    "Content-Length: " (number->string blen) "\r\n")
                     "")
                   "Connection: close\r\n\r\n"
                   body)))

(def (router-backend-http-request backend method path body bearer-tok)
  (with-exception-catcher
    (lambda (_e)
      `((ok . #f) (status . 502) (status-str . "502 Bad Gateway") (headers . ()) (body . "")))
    (lambda ()
      (let* ((host (router-aref backend 'host (host-default-loopback-address)))
             (port (router-aref backend 'port 80))
             (p    (host-transport-open-tcp-client (list server-address: host port-number: port char-encoding: 'UTF-8))))
        (dynamic-wind
          (lambda () #t)
          (lambda ()
            (display (router-format-http-request method path host port body bearer-tok) p)
            (force-output p)
            (let ((sline (read-line p)))
              (if (eof-object? sline)
                `((ok . #f) (status . 502) (status-str . "502 Bad Gateway") (headers . ()) (body . ""))
                (let* ((st   (router-parse-http-status sline))
                       (hdrs (router-read-http-headers p))
                       (resp (router-read-all-string p)))
                  `((ok . #t) (status . ,(car st)) (status-str . ,(cdr st))
                    (headers . ,hdrs) (body . ,resp))))))
          (lambda () (with-exception-catcher %cluster-router-policy-record-fault-false! (lambda () (host-port-close! p)))))))))

(def (router-parse-req-method-path rl)
  (let* ((clean (if (string? rl) (router-strip-cr rl) ""))
         (sp1   (http-str-find-sub clean " " 0))
         (m0    (if sp1 (substring clean 0 sp1) "GET"))
         (m     (if (%http-token-safe? m0) m0 "GET"))
         (r1    (if sp1 (substring clean (fx+ sp1 1) (string-length clean)) "/"))
         (sp2   (http-str-find-sub r1 " " 0))
         (raw   (if sp2 (substring r1 0 sp2) r1))
         (qm    (http-str-find-sub raw "?" 0))
         (pth0  (if qm (substring raw 0 qm) raw))
         (pth   (if (%http-path-safe? pth0) pth0 "/")))
    (cons m pth)))

;; Zero-alloc O(1)-length-filtered hop-by-hop header filter.
(def (router-filter-proxy-headers hdrs)
  (let lp ((xs hdrs) (out '()))
    (if (null? xs)
      (reverse out)
      (let ((e (car xs)))
        (if (%hop-by-hop-header? (car e))
          (lp (cdr xs) out)
          (lp (cdr xs) (cons e out)))))))

(def (router-member-int? x xs) => :boolean
  (if (fixnum? x)
    (let ((fx (:- x :fixnum)))
      (if (let lp ((ys xs))
            (cond ((null? ys) #f)
                  ((let ((y (car ys))) (and (fixnum? y) (fx= (:- y :fixnum) fx))) #t)
                  (else (lp (cdr ys)))))
        #t #f))
    (if (let lp ((ys xs))
          (cond ((null? ys) #f)
                ((= (car ys) x) #t)
                (else (lp (cdr ys)))))
      #t #f)))
