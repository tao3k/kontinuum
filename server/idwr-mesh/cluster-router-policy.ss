;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: JSON-Proto Cluster Router Policy Contract & Lightweight
;;; HTTP/1.1 Backend Client Utilities
;;; (`server/idwr-mesh/cluster-router-policy.ss`, `REQ-IDWR-95`).
;;;
;;; Zero `:clan/poo/type` bloat — uses `protocol-json-proto.ss` + `:clan/poo/object`
;;; and Gambit's built-in `open-tcp-client` only.

(export ClusterRouterPolicyContract
        ClusterRouterPolicyBase.
        cluster-router-policy-default
        cluster-router-policy-load-file
        cluster-router-policy-load-datum
        cluster-router-policy->json
        router-aref
        router-strip-cr
        router-trim-ws
        router-parse-backend-spec
        router-parse-http-status
        router-read-all-string
        router-read-http-headers
        router-header-ref
        router-backend-http-request
        router-parse-req-method-path
        router-filter-proxy-headers
        router-member-int?)

(import (only-in :clan/poo/object .def .o .ref)
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router
        :tao3k/kontinuum/server/idwr-mesh/protocol-json-proto)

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

(.def (ClusterRouterPolicyBase. self)
  policy-id:                   "kontinuum-epp-cluster-router-base"
  extends:                     ""
  standard-family:             "kubernetes-gie-epp"
  routing-strategy:            "cache-affinity-load-aware"
  probe-endpoint:              "/v1/routing/cache-affinity"
  health-endpoint:             "/readyz"
  protocol-discovery-endpoint: "/v1/protocols"
  same-model-weight:           1.0
  spectral-bridge-weight:      0.85
  inflight-penalty:            0.1
  failover-on-status:          '(503 502 504)
  max-failover-attempts:       2
  forward-auth-header:         #t
  sticky-header:               "X-Cache-Affinity-Key"
  routed-node-header:          "X-Routed-Node-ID"
  failover-header:             "X-Router-Failover"
  routing-reason-header:       "X-Router-Decision"
  emmu-native-only:            #t)

(def %default-router-policy-layer
  (json-proto ClusterRouterPolicyContract "./protocols/cluster-router-policy.json"))

(def (cluster-router-policy-default)
  (proto-compose %default-router-policy-layer ClusterRouterPolicyBase.))

(def (cluster-router-policy-load-file path (base (cluster-router-policy-default)))
  (let* ((dir   (path-directory path))
         (layer (json-proto-at ClusterRouterPolicyContract path (if (> (string-length dir) 0) dir "."))))
    (proto-compose layer base)))

(def (cluster-router-policy-load-datum datum (base (cluster-router-policy-default)) source: (src "<inline>"))
  (let ((layer (json-proto-datum ClusterRouterPolicyContract datum source: src)))
    (proto-compose layer base)))

(def (cluster-router-policy->json policy)
  (proto->json-hash ClusterRouterPolicyContract policy))

(def (router-aref a k dflt)
  (let ((p (assoc k a))) (if p (cdr p) dflt)))

(def (router-strip-cr s)
  (let ((n (string-length s)))
    (if (and (> n 0) (char=? (string-ref s (- n 1)) #\return))
      (substring s 0 (- n 1))
      s)))

(def (router-trim-ws s)
  (let* ((n (string-length s))
         (i (let lp ((k 0))
              (if (and (< k n) (let ((c (string-ref s k)))
                                 (or (char=? c #\space) (char=? c #\tab))))
                (lp (+ k 1)) k)))
         (j (let lp ((k n))
              (if (and (> k i) (let ((c (string-ref s (- k 1))))
                                 (or (char=? c #\space) (char=? c #\tab)
                                     (char=? c #\return) (char=? c #\newline))))
                (lp (- k 1)) k))))
    (substring s i j)))

(def (router-parse-backend-spec spec idx)
  (cond
   ((pair? spec)
    (let ((host (car spec)) (port (cdr spec)))
      `((idx . ,idx) (host . ,host) (port . ,port)
        (url . ,(string-append "http://" host ":" (number->string port))))))
   ((string? spec)
    (let* ((s0   (router-trim-ws spec))
           (s1   (cond
                  ((and (>= (string-length s0) 7) (string=? (substring s0 0 7) "http://"))
                   (substring s0 7 (string-length s0)))
                  ((and (>= (string-length s0) 8) (string=? (substring s0 0 8) "https://"))
                   (substring s0 8 (string-length s0)))
                  (else s0)))
           (sl   (http-str-find-sub s1 "/" 0))
           (hp   (if sl (substring s1 0 sl) s1))
           (col  (http-str-find-sub hp ":" 0))
           (host (if col (substring hp 0 col) hp))
           (port (if col (or (string->number (substring hp (+ col 1) (string-length hp))) 80) 80)))
      `((idx . ,idx) (host . ,host) (port . ,port)
        (url . ,(string-append "http://" host ":" (number->string port))))))
   (else (error "cluster-router-policy: invalid backend spec" spec))))

(def (router-parse-http-status line)
  (let* ((clean (router-strip-cr line))
         (sp1   (http-str-find-sub clean " " 0)))
    (if (not sp1)
      (cons 502 "502 Bad Gateway")
      (let* ((rest (substring clean (+ sp1 1) (string-length clean)))
             (sp2  (http-str-find-sub rest " " 0))
             (cstr (if sp2 (substring rest 0 sp2) rest))
             (code (or (string->number cstr) 502)))
        (cons (inexact->exact code) rest)))))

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
                            (router-trim-ws (substring clean (+ col 1) (string-length clean))))
                      acc))
            (lp acc)))))))

(def (router-header-ref hdrs name-lower dflt)
  (let lp ((xs hdrs))
    (cond ((null? xs) dflt)
          ((string=? (string-downcase (caar xs)) name-lower) (cdar xs))
          (else (lp (cdr xs))))))

(def (router-backend-http-request backend method path body bearer-tok)
  (with-exception-catcher
    (lambda (_e)
      `((ok . #f) (status . 502) (status-str . "502 Bad Gateway") (headers . ()) (body . "")))
    (lambda ()
      (let* ((host (router-aref backend 'host "127.0.0.1"))
             (port (router-aref backend 'port 80))
             (p    (open-tcp-client (list server-address: host port-number: port char-encoding: 'UTF-8)))
             (blen (u8vector-length (string->utf8 body))))
        (dynamic-wind
          (lambda () #t)
          (lambda ()
            (display (string-append method " " path " HTTP/1.1\r\n"
                                    "Host: " host ":" (number->string port) "\r\n"
                                    (if (and (string? bearer-tok) (> (string-length bearer-tok) 0))
                                      (string-append "Authorization: Bearer " bearer-tok "\r\n")
                                      "")
                                    (if (> blen 0)
                                      (string-append "Content-Type: application/json\r\n"
                                                     "Content-Length: " (number->string blen) "\r\n")
                                      "")
                                    "Connection: close\r\n\r\n"
                                    body)
                     p)
            (force-output p)
            (let ((sline (read-line p)))
              (if (eof-object? sline)
                `((ok . #f) (status . 502) (status-str . "502 Bad Gateway") (headers . ()) (body . ""))
                (let* ((st   (router-parse-http-status sline))
                       (hdrs (router-read-http-headers p))
                       (resp (router-read-all-string p)))
                  `((ok . #t) (status . ,(car st)) (status-str . ,(cdr st))
                    (headers . ,hdrs) (body . ,resp))))))
          (lambda () (with-exception-catcher (lambda (_e) #f) (lambda () (close-port p)))))))))

(def (router-parse-req-method-path rl)
  (let* ((sp1 (http-str-find-sub rl " " 0))
         (m   (if sp1 (substring rl 0 sp1) "GET"))
         (r1  (if sp1 (substring rl (+ sp1 1) (string-length rl)) "/"))
         (sp2 (http-str-find-sub r1 " " 0))
         (raw (if sp2 (substring r1 0 sp2) r1))
         (qm  (http-str-find-sub raw "?" 0))
         (pth (if qm (substring raw 0 qm) raw)))
    (cons m pth)))

(def (router-filter-proxy-headers hdrs)
  (let lp ((xs hdrs) (out '()))
    (if (null? xs)
      (reverse out)
      (let ((k (string-downcase (caar xs))))
        (if (or (string=? k "content-length")
                (string=? k "connection")
                (string=? k "transfer-encoding")
                (string=? k "content-type"))
          (lp (cdr xs) out)
          (lp (cdr xs) (cons (car xs) out)))))))

(def (router-member-int? x xs)
  (let lp ((ys xs))
    (cond ((null? ys) #f)
          ((= (car ys) x) #t)
          (else (lp (cdr ys))))))
