;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Profiles.Config
;;; Feature:   HttpServerConfigDomain
;;;
;;; Canonical L1 `json-proto` Dynamic Configuration Domain (`http-server:` in
;;; `Profiles.Config`) governing the pure Gerbil-stdlib HTTP Server Framework
;;; (`HttpServerFrameworkAndFeatureConfigDispatchLaw.lean`).
;;;
;;; Every HTTP server instance and mounted module pulls its validated transport
;;; bounds directly from `Runtime.config` via the POO Feature system — zero
;;; hardcoded ports, timeouts, connection caps, or payload limits inside `server/`.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO upward `runtime/` imports,
;;; ZERO raw mutex, ZERO `Any`.

(import (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        "types.ss")

(export
  (struct-out http-server-config-desc)
  HttpServerConfigContract
  http-server-config-proto->desc
  HttpServerConfigProfile.
  validate-http-server-config-proto!
  http-server-config-bounds-valid?
  HttpServerConfigDomain.)

(define-proto-struct
  (http-server-config-desc
   HttpServerConfigContract
   %http-server-config-proto->desc-raw
   tao3k/kontinuum#http-server-config-desc)
  ((profile-id          :symbol  ProtoSymbol  'http-server-default)
   (listen-host         :string  ProtoString  "127.0.0.1")
   (listen-port         :fixnum  ProtoInteger 19440)
   (max-connections     :fixnum  ProtoInteger 512)
   (request-timeout-s   :fixnum  ProtoInteger 60)
   (response-timeout-s  :fixnum  ProtoInteger 600)
   (max-body-bytes      :fixnum  ProtoInteger 33554432)
   (max-header-bytes    :fixnum  ProtoInteger 16384)
   (keep-alive-enabled  :boolean ProtoBool    #t)
   (sse-flush-bytes     :fixnum  ProtoInteger 4096)
   (admin-auth-required :boolean ProtoBool    #f)
   (drain-timeout-s     :fixnum  ProtoInteger 15)))

;; Pure Lean-bound admissibility predicate matching `httpServerConfigValid`.
(def (http-server-config-bounds-valid?
       (port : :fixnum)
       (max-conns : :fixnum)
       (req-to-s : :fixnum)
       (resp-to-s : :fixnum)
       (max-body : :fixnum)
       (max-hdr : :fixnum)
       (sse-flush : :fixnum)
       (drain-to-s : :fixnum)) => :boolean
  (and (fx>= port 0) (fx<= port 65535)
       (fx>= max-conns 1) (fx<= max-conns 65536)
       (fx>= req-to-s 1) (fx<= req-to-s 3600)
       (fx>= resp-to-s 1) (fx<= resp-to-s 7200)
       (fx<= req-to-s resp-to-s)
       (fx>= max-body 1024) (fx<= max-body 268435456)
       (fx>= max-hdr 1024) (fx<= max-hdr 1048576)
       (fx>= sse-flush 64) (fx<= sse-flush 1048576)
       (fx>= drain-to-s 1) (fx<= drain-to-s 300)))

(def (validate-http-server-config-proto! proto)
  (let ((pid   (.@ proto profile-id))
        (host  (.@ proto listen-host))
        (port  (.@ proto listen-port))
        (mcon  (.@ proto max-connections))
        (reqt  (.@ proto request-timeout-s))
        (respt (.@ proto response-timeout-s))
        (mbody (.@ proto max-body-bytes))
        (mhdr  (.@ proto max-header-bytes))
        (ka    (.@ proto keep-alive-enabled))
        (ssef  (.@ proto sse-flush-bytes))
        (auth  (.@ proto admin-auth-required))
        (drain (.@ proto drain-timeout-s)))
    (unless (symbol? pid)
      (error "HttpServerConfig: profile-id must be a symbol" pid))
    (unless (and (string? host) (fx> (string-length host) 0))
      (error "HttpServerConfig: listen-host must be a non-empty string" host))
    (unless (and (boolean? ka) (boolean? auth))
      (error "HttpServerConfig: boolean flags required" (list ka auth)))
    (unless (and (fixnum? port) (fixnum? mcon) (fixnum? reqt) (fixnum? respt)
                 (fixnum? mbody) (fixnum? mhdr) (fixnum? ssef) (fixnum? drain)
                 (http-server-config-bounds-valid?
                   port mcon reqt respt mbody mhdr ssef drain))
      (error "HttpServerConfig: transport bounds violated"
             (list 'port port 'max-connections mcon
                   'request-timeout-s reqt 'response-timeout-s respt
                   'max-body-bytes mbody 'max-header-bytes mhdr
                   'sse-flush-bytes ssef 'drain-timeout-s drain)))
    #t))

(def (http-server-config-proto->desc proto) => http-server-config-desc
  (validate-http-server-config-proto! proto)
  (%http-server-config-proto->desc-raw proto))

(.def (HttpServerConfigProfile. self)
  profile-id:          'http-server-default
  listen-host:         "127.0.0.1"
  listen-port:         19440
  max-connections:     512
  request-timeout-s:   60
  response-timeout-s:  600
  max-body-bytes:      33554432
  max-header-bytes:    16384
  keep-alive-enabled:  #t
  sse-flush-bytes:     4096
  admin-auth-required: #f
  drain-timeout-s:     15
  .to-desc:            (lambda () (http-server-config-proto->desc self))
  .to-json:            (lambda () (proto->json-hash HttpServerConfigContract self))
  .extend:             (lambda (layer) (proto-compose layer self)))

(.def (HttpServerConfigDomain. @ [ConfigDomainBase.])
  domain-id:      'http-server
  schema-version: 1
  contract:       HttpServerConfigContract
  base-proto:     HttpServerConfigProfile.
  validator:      http-server-config-proto->desc
  cold-slots:     '(listen-host listen-port)
  slot-aliases:   (list (cons 'port (cons 'listen-port #f))
                        (cons 'host (cons 'listen-host #f))
                        (cons 'max-conns (cons 'max-connections #f))
                        (cons 'read-timeout-s (cons 'request-timeout-s #f))
                        (cons 'write-timeout-s (cons 'response-timeout-s #f)))
  retired-slots:  (list (cons 'raw-tcp-http-parser
                              (cons "Removed: HTTP transport runs natively on Gerbil stdlib :std/net/http/server via HostHttpServerCap."
                                    'max-connections))))
