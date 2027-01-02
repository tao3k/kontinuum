;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-Shackle Tri-Backend Hardware Interconnect Capability Probe &
;;; Canonical Handshake Offer Synthesizer
;;; (`server/actor-protocol/features/staging-transport/hardware-capability-probe.ss`,
;;;  `48.05` Apple TB5 `librdma`, `48.06` Linux RoCEv2/IB `libibverbs`,
;;;  `48.07` Huawei Ascend DaVinci HIXL/UDMA, + Local SHM Fallback).
;;;
;;; Strictly ZERO C/FFI imports, ZERO OS subprocess forks, ZERO OS mutexes:
;;;   - Inspects sanitized host topology descriptors (or live Tier-1
;;;     `HostEnvCap.` / `HostOsTelemetryCap.` environment & sysfs markers) to
;;;     select the highest-tier valid hardware backend fail-closed:
;;;       * Apple TB5 (`48.05`): selects raw `rdma_enX`, skips/rejects `bridge0`
;;;         (`tb5-bridge0-downgrade`), locks `mr-count == 1`, clamps `qp-limit`
;;;         to `1..10`.
;;;       * Linux RoCEv2/IB (`48.06`): selects valid verbs HCA interface
;;;         (rejecting `lo`/`bridge0`), preserves `gid-index` & `ib-imm-capable?`,
;;;         and degrades cleanly to `local-shm` if no verbs device is present.
;;;       * Huawei Ascend (`48.07`): requires NPU presence and disjoint Plane-F
;;;         (`'hixl-plane-f`), rejecting `'ub-moe` contention fail-closed onto
;;;         `local-shm` while verifying canonical 512B-aligned 4-bucket offsets.
;;;       * Universal Local Fallback: uses `file-shm` when a backing path is
;;;         supplied or zero-copy `still-loopback` otherwise.
;;;   - Synthesizes canonical `staging-handshake-offer`s with deterministic
;;;     positive 23-bit QPNs so peers auto-negotiate over encrypted mTLS
;;;     `ensemble-control-actor` with zero manual static QPN/offset boilerplate.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-trim)
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-u8vector-range)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-env-get
                 host-os-port-kind)
        (only-in :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
                 +interconnect-max-uc-qps+
                 +interconnect-prov-still-loopback+
                 +interconnect-prov-file-shm+
                 +interconnect-prov-ibverbs-uc+
                 +interconnect-prov-ascend-p2p+
                 interconnect-probe-native-caps)
        "./ensemble-wire-adapter.ss"
        "./pd-staging-handoff.ss"
        "./control-plane-handshake.ss")

(export
  (struct-out staging-hardware-probe-input)
  (struct-out staging-hardware-capability)
  probe-staging-hardware-from-input
  collect-host-staging-hardware-input
  probe-local-staging-hardware
  derive-deterministic-staging-qpn
  synthesize-local-staging-offer
  open-staging-transport-from-probe
  staging-hardware-capability-snapshot)

(defstruct staging-hardware-probe-input
  ((os-kind            : :symbol)   ; 'macos | 'linux | 'unknown
   (requested-profile  : :t)        ; #f | 'auto | 'apple-tb5 | 'linux-rocev2 | 'ascend-hixl | 'local-shm | 'file-shm
   (iface-candidates   : :list)     ; ordered list of candidate interface strings
   (gid-index          : :fixnum)
   (ib-imm-capable?    : :boolean)
   (ascend-die-id      : :fixnum)
   (ascend-plane-sym   : :symbol)   ; 'hixl-plane-f | 'ub-moe | 'none
   (ascend-npu-present? : :boolean)
   (shm-path           : :t)        ; string or #f
   (qp-limit-override  : :fixnum))  ; 0 = default (10), else clamped 1..10
  id: tao3k/kontinuum#staging-hardware-probe-input
  final: #t)

(defstruct staging-hardware-capability
  ((selected-backend : :symbol)     ; 'apple-tb5 | 'linux-rocev2 | 'ascend-hixl | 'local-shm
   (profile-name     : :symbol)     ; 'apple-tb5 | 'linux-rocev2 | 'ascend-hixl | 'file-shm | 'local-shm
   (provider-kind    : :fixnum)
   (iface-name       : :string)
   (qp-limit         : :fixnum)     ; strictly 1..10
   (mr-count         : :fixnum)     ; strictly 1
   (gid-index        : :fixnum)
   (plane-sym        : :symbol)     ; 'hixl-plane-f | 'none
   (die-id           : :fixnum)
   (ib-imm-capable?  : :boolean)
   (degraded?        : :boolean)
   (degrade-reason   : :symbol)
   (bucket-offsets   : :vector))
  id: tao3k/kontinuum#staging-hardware-capability
  final: #t)

(def (%str-prefix? (s : :string) (pfx : :string)) => :boolean
  (let ((slen (string-length s))
        (plen (string-length pfx)))
    (if (fx< slen plen)
      #f
      (let lp ((i 0))
        (cond
          ((fx>= i plen) #t)
          ((char=? (string-ref s i) (string-ref pfx i)) (lp (fx+ i 1)))
          (else #f))))))

(def (%raw-tb5-rdma-iface? (s : :t)) => :boolean
  (and (string? s)
       (let ((st (:- s :string)))
         (and (fx> (string-length st) 7)
              (%str-prefix? st "rdma_en")))))

(def (%valid-roce-verbs-iface? (s : :t)) => :boolean
  (and (string? s)
       (let ((st (:- s :string)))
         (and (fx> (string-length st) 0)
              (not (string=? st "lo"))
              (not (%str-prefix? st "bridge"))))))

(def (%find-first-iface (pred : :procedure) (xs : :list))
  (let lp ((rest xs))
    (cond
      ((null? rest) #f)
      ((pred (car rest)) (car rest))
      (else (lp (cdr rest))))))

(def (%clamp-qp-limit (raw : :fixnum)) => :fixnum
  (if (fx<= raw 0)
    +interconnect-max-uc-qps+
    (fxmin +interconnect-max-uc-qps+ raw)))

(def (%normalize-requested-profile raw)
  (cond
    ((symbol? raw) raw)
    ((and (string? raw) (fx> (string-length raw) 0))
     (string->symbol (str-trim raw)))
    (else #f)))

(def (%parse-bool-env (s : :t) (defval : :boolean)) => :boolean
  (if (not (string? s))
    defval
    (let ((t (str-trim (:- s :string))))
      (cond
        ((or (string=? t "1") (string=? t "true") (string=? t "yes")) #t)
        ((or (string=? t "0") (string=? t "false") (string=? t "no")) #f)
        (else defval)))))

(def (%parse-nonneg-fx-env (s : :t) (defval : :fixnum)) => :fixnum
  (if (not (string? s))
    defval
    (let ((n (string->number (str-trim (:- s :string)))))
      (if (and (fixnum? n) (fx>= n 0)) n defval))))

(def (%split-ifaces-csv (s : :t)) => :list
  (if (not (and (string? s) (fx> (string-length s) 0)))
    '()
    (let lp ((parts (string-split (:- s :string) #\,)) (acc '()))
      (if (null? parts)
        (reverse acc)
        (let ((t (str-trim (car parts))))
          (lp (cdr parts) (if (fx> (string-length t) 0) (cons t acc) acc)))))))

(def (%make-local-shm-cap
       (shm-path : :t)
       (qlim : :fixnum)
       (degraded? : :boolean)
       (reason : :symbol)) => staging-hardware-capability
  (let* ((has-path? (and (string? shm-path) (fx> (string-length shm-path) 0)))
         (prof      (if has-path? 'file-shm 'local-shm))
         (prov      (if has-path? +interconnect-prov-file-shm+ +interconnect-prov-still-loopback+)))
    (make-staging-hardware-capability
      'local-shm prof prov "shm0" qlim 1 0 'none 0 #f
      degraded? reason (make-canonical-staging-bucket-offsets))))

(def (%probe-apple-tb5
       (inp : staging-hardware-probe-input)
       (qlim : :fixnum)
       (strict-requested? : :boolean)) => staging-hardware-capability
  (using (in inp :- staging-hardware-probe-input)
    (let ((rdma-if (%find-first-iface %raw-tb5-rdma-iface? in.iface-candidates))
          (offs    (make-canonical-staging-bucket-offsets)))
      (if (string? rdma-if)
        (make-staging-hardware-capability
          'apple-tb5 'apple-tb5 +interconnect-prov-ibverbs-uc+
          (:- rdma-if :string) qlim 1 (fxmax 0 in.gid-index) 'none 0 #f
          #f 'none offs)
        (if strict-requested?
          ;; Explicit TB5 request without raw `rdma_enX`: advertise `"bridge0"` so
          ;; pre-RTR admission fail-closes onto `'downgrade-ip-bypass` (`bridgeZeroBound == 0`).
          (make-staging-hardware-capability
            'apple-tb5 'apple-tb5 +interconnect-prov-still-loopback+
            "bridge0" qlim 1 0 'none 0 #f
            #t 'tb5-bridge0-downgrade offs)
          (%make-local-shm-cap in.shm-path qlim #t 'auto-local-shm-fallback))))))

(def (%probe-linux-rocev2
       (inp : staging-hardware-probe-input)
       (qlim : :fixnum)
       (strict-requested? : :boolean)) => staging-hardware-capability
  (using (in inp :- staging-hardware-probe-input)
    (let ((verbs-if (%find-first-iface %valid-roce-verbs-iface? in.iface-candidates))
          (offs     (make-canonical-staging-bucket-offsets)))
      (if (string? verbs-if)
        (make-staging-hardware-capability
          'linux-rocev2 'linux-rocev2 +interconnect-prov-ibverbs-uc+
          (:- verbs-if :string) qlim 1 (fxmax 0 in.gid-index) 'none 0 in.ib-imm-capable?
          #f 'none offs)
        (%make-local-shm-cap
          in.shm-path qlim #t
          (if strict-requested? 'rocev2-no-verbs-device 'auto-local-shm-fallback))))))

(def (%probe-ascend-hixl
       (inp : staging-hardware-probe-input)
       (qlim : :fixnum)
       (strict-requested? : :boolean)) => staging-hardware-capability
  (using (in inp :- staging-hardware-probe-input)
    (let ((offs (make-canonical-staging-bucket-offsets)))
      (cond
        ((not in.ascend-npu-present?)
         (%make-local-shm-cap
           in.shm-path qlim #t
           (if strict-requested? 'ascend-no-npu-device 'auto-local-shm-fallback)))
        ((not (eq? in.ascend-plane-sym 'hixl-plane-f))
         (%make-local-shm-cap in.shm-path qlim #t 'ascend-ub-plane-rejected))
        (else
         (let ((hixl-if (or (%find-first-iface %valid-roce-verbs-iface? in.iface-candidates)
                            "hixl0")))
           (make-staging-hardware-capability
             'ascend-hixl 'ascend-hixl +interconnect-prov-ascend-p2p+
             (:- hixl-if :string) qlim 1 0 'hixl-plane-f (fxmax 0 in.ascend-die-id) #f
             #f 'none offs)))))))

;; Pure deterministic hardware-capability resolver over sanitized topology input.
(def (probe-staging-hardware-from-input
       (inp : staging-hardware-probe-input)) => staging-hardware-capability
  (using (in inp :- staging-hardware-probe-input)
    (let ((req  (%normalize-requested-profile in.requested-profile))
          (qlim (%clamp-qp-limit in.qp-limit-override)))
      (case req
        ((apple-tb5)
         (%probe-apple-tb5 inp qlim #t))
        ((linux-rocev2)
         (%probe-linux-rocev2 inp qlim #t))
        ((ascend-hixl)
         (%probe-ascend-hixl inp qlim #t))
        ((local-shm file-shm)
         (%make-local-shm-cap in.shm-path qlim #f 'none))
        (else
         ;; `'auto` or unspecified: probe hardware topology by OS/device presence,
         ;; falling back fail-safe to `local-shm` / `file-shm`.
         (cond
           ((eq? in.os-kind 'macos)
            (%probe-apple-tb5 inp qlim #f))
           (in.ascend-npu-present?
            (%probe-ascend-hixl inp qlim #f))
           ((eq? in.os-kind 'linux)
            (%probe-linux-rocev2 inp qlim #f))
           (else
            (%make-local-shm-cap in.shm-path qlim #t 'auto-local-shm-fallback))))))))

;; Collect sanitized hardware probe input via Tier-1 `HostEnvCap.` & native zero-fork
;; `interconnect-probe-native-caps` (ZERO C/FFI in server, ZERO subprocess forks, hermetic).
(def (collect-host-staging-hardware-input
       profile-override: (profile-override : :t := #f)
       path-override: (path-override : :t := #f)) => staging-hardware-probe-input
  (let* ((os-k       (host-os-port-kind))
         (req-raw    (or profile-override (host-env-get "KONTINUUM_STAGING_PROFILE" #f)))
         (shm-path   (or path-override (host-env-get "KONTINUUM_STAGING_TRANSPORT_PATH" #f)))
         (ifaces-env (host-env-get "KONTINUUM_STAGING_IFACES" #f))
         (native-cap (and (not (string? ifaces-env)) (interconnect-probe-native-caps)))
         (native-os  (let ((p (and (list? native-cap) (assq 'os-kind native-cap))))
                       (and p (cdr p))))
         (native-ib? (let ((p (and (list? native-cap) (assq 'sysfs-infiniband? native-cap))))
                       (and p (cdr p) #t)))
         (native-ifs (let ((p (and (list? native-cap) (eq? native-os os-k)
                                   (or (not (eq? os-k 'linux)) native-ib?)
                                   (assq 'ifaces native-cap))))
                       (if (and p (list? (cdr p))) (cdr p) '())))
         (ifaces     (if (string? ifaces-env) (%split-ifaces-csv ifaces-env) native-ifs))
         (gid-idx    (%parse-nonneg-fx-env (host-env-get "KONTINUUM_STAGING_GID_INDEX" #f) 0))
         (ib-imm?    (%parse-bool-env (host-env-get "KONTINUUM_STAGING_IB_IMM" #f) #f))
         (die-id     (%parse-nonneg-fx-env (host-env-get "KONTINUUM_STAGING_ASCEND_DIE" #f) 0))
         (plane-raw  (host-env-get "KONTINUUM_STAGING_ASCEND_PLANE" #f))
         (plane-sym  (if (and (string? plane-raw) (fx> (string-length (str-trim plane-raw)) 0))
                       (string->symbol (str-trim plane-raw))
                       'hixl-plane-f))
         (npu-env    (host-env-get "KONTINUUM_STAGING_ASCEND_NPU" #f))
         (npu-nat?   (let ((p (and (list? native-cap) (assq 'ascend-npu-present? native-cap))))
                       (and p (cdr p) #t)))
         (npu-pres?  (if (string? npu-env)
                       (%parse-bool-env npu-env #f)
                       (or npu-nat? (and (eq? os-k 'linux) (file-exists? "/dev/davinci0")))))
         (qpl-ov     (%parse-nonneg-fx-env (host-env-get "KONTINUUM_STAGING_QP_LIMIT" #f) 0)))
    (make-staging-hardware-probe-input
      os-k req-raw ifaces gid-idx ib-imm? die-id plane-sym npu-pres? shm-path qpl-ov)))

(def (probe-local-staging-hardware
       profile-override: (profile-override : :t := #f)
       path-override: (path-override : :t := #f)) => staging-hardware-capability
  (probe-staging-hardware-from-input
    (collect-host-staging-hardware-input
      profile-override: profile-override
      path-override: path-override)))

;; Deterministic positive 23-bit QPN derived from DID + session epoch (1 .. #x7FFFFE).
(def (derive-deterministic-staging-qpn
       (did : :string)
       (epoch : :fixnum := 1)) => :fixnum
  (let* ((n (string-length did))
         (u (make-u8vector (fx+ n 4) 0)))
    (let lp ((i 0))
      (when (fx< i n)
        (u8vector-set! u i (fxand (char->integer (string-ref did i)) #xFF))
        (lp (fx+ i 1))))
    (let ((ep (fxmax 0 epoch)))
      (u8vector-set! u n        (fxand ep #xFF))
      (u8vector-set! u (fx+ n 1) (fxand (fxarithmetic-shift-right ep 8) #xFF))
      (u8vector-set! u (fx+ n 2) (fxand (fxarithmetic-shift-right ep 16) #xFF))
      (u8vector-set! u (fx+ n 3) (fxand (fxarithmetic-shift-right ep 24) #xFF)))
    (let* ((h   (fnv64-u8vector-range u 0 (fx+ n 4)))
           (lo  (if (fixnum? h) (fxand h #x7FFFFF) (:- (bitwise-and h #x7FFFFF) :fixnum))))
      (fx+ 1 (fxmodulo lo #x7FFFFE)))))

;; Synthesize a canonical `staging-handshake-offer` directly from the probed hardware capability.
(def (synthesize-local-staging-offer
       (local-did : :string)
       (cap : staging-hardware-capability)
       ucan-cap-slot: (ucan-cap-slot : :fixnum := 1)
       session-epoch: (session-epoch : :fixnum := 1)
       qpn-override: (qpn-override : :fixnum := 0)) => staging-handshake-offer
  (using (c cap :- staging-hardware-capability)
    (let ((qpn (if (fx> qpn-override 0)
                 qpn-override
                 (derive-deterministic-staging-qpn local-did session-epoch))))
      (make-staging-handshake-offer
        local-did
        c.selected-backend
        c.iface-name
        qpn
        c.gid-index
        c.bucket-offsets
        ucan-cap-slot
        c.mr-count
        session-epoch
        c.plane-sym
        c.die-id
        c.ib-imm-capable?))))

;; Opt-in hardware-probed bootstrap for `serve-ensemble` and distributed workers.
;; Returns `(values transport hw-cap)` or `(values #f #f)` when disabled.
(def (open-staging-transport-from-probe
       (did : :string)
       fallback-host: (fallback-host : :t := #f)
       profile-override: (profile-override : :t := #f)
       path-override: (path-override : :t := #f))
  (let* ((env-prof (or profile-override (host-env-get "KONTINUUM_STAGING_PROFILE" #f)))
         (env-path (or path-override (host-env-get "KONTINUUM_STAGING_TRANSPORT_PATH" #f)))
         (has-prof? (or (symbol? env-prof)
                        (and (string? env-prof) (fx> (string-length (str-trim env-prof)) 0))))
         (has-path? (and (string? env-path) (fx> (string-length env-path) 0))))
    (if (not (or has-prof? has-path?))
      (values #f #f)
      (let* ((cap  (probe-local-staging-hardware
                     profile-override: (if has-prof? env-prof 'auto)
                     path-override: (if has-path? env-path #f)))
             (spec (resolve-staging-transport-profile
                     (staging-hardware-capability-profile-name cap)
                     (if has-path? env-path #f)))
             (tr   (create-staging-ensemble-wire-transport
                     did
                     (staging-hardware-capability-provider-kind cap)
                     (if has-path? env-path #f)
                     (staging-hardware-capability-qp-limit cap)
                     fallback-host
                     (staging-profile-spec-policy spec))))
        (values tr cap)))))

(def (staging-hardware-capability-snapshot
       (cap : staging-hardware-capability)) => :list
  (using (c cap :- staging-hardware-capability)
    `((selected-backend . ,c.selected-backend)
      (profile-name     . ,c.profile-name)
      (provider-kind    . ,c.provider-kind)
      (iface-name       . ,c.iface-name)
      (qp-limit         . ,c.qp-limit)
      (mr-count         . ,c.mr-count)
      (gid-index        . ,c.gid-index)
      (plane-sym        . ,c.plane-sym)
      (die-id           . ,c.die-id)
      (ib-imm-capable   . ,c.ib-imm-capable?)
      (degraded         . ,c.degraded?)
      (degrade-reason   . ,c.degrade-reason))))
