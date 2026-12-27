;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Runtime Cross-Architecture Extensible Byzantine Epistemic Federation Feature
;;; over the `32 MiB` Universal Staging Ring
;;; (`runtime/emmu-kv/features/epistemic-federation/objects.ss`).
;;;
;;; Closes the live runtime loop over:
;;;   1. `BlindInterconnectPortCap.` (`32 MiB` C11 `mmap`/loopback/verbs staging
;;;      arena with `10-QP` TB5 ceiling and parallel IP-escape lane);
;;;   2. `EpistemicFederationEngine.` (`64B` open-sort wire codec, multi-hop
;;;      tropical risk conservation, staked negative-EV Sybil deterrence,
;;;      three-zone `Tier-C` cross-silicon adjudication, live
;;;      `FormalProofKernelCap.` `attestDigest` & `closePending`);
;;;   3. Direct `Tier-0` zero-GPU-wave mounting of verified `E_univ` Lemma
;;;      Cartridges into `(emmu +sgpt-plasticity)` `L0` Morphism TLB;
;;;   4. `Bucket-3` `2 x 8 MiB` Ping-Pong $\Sigma_c^{(4)}$ cut-set snapshotting
;;;      and `< 16` tail-token `SIGKILL` hot-takeover;
;;;   5. Lock-free 128B `still` telemetry sink (`still-telemetry-sink`).
;;;
;;; Strictly ZERO C/FFI, ZERO raw OS mutexes, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/std/telemetry/objects
        (only-in :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
                 +interconnect-prov-still-loopback+
                 +interconnect-prov-ip-escape+
                 +interconnect-max-uc-qps+
                 +interconnect-status-ok+
                 +interconnect-status-uc-dropped+
                 +interconnect-status-qp-cap-evict+
                 +interconnect-status-ring-full+
                 blind-interconnect-endpoint
                 interconnect-open-endpoint!
                 interconnect-ep-post-doorbell!
                 interconnect-ep-harvest!
                 interconnect-ep-write-slice!
                 interconnect-ep-read-slice!
                 interconnect-ep-close!)
        :tao3k/kontinuum/std/algorithms/epistemic-federation
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/sgpt-plasticity/objects
                 sgpt-plasticity-runtime
                 sgpt-plasticity-runtime-install-morphism!))

(export
  (struct-out epistemic-federation-runtime)
  default-epistemic-federation-telemetry-sink
  epistemic-federation-metrics
  reset-epistemic-federation-metrics!
  epistemic-federation-runtime-create
  epistemic-federation-runtime-close!
  epistemic-federation-register-sort!
  epistemic-federation-send-envelope!
  epistemic-federation-receive-and-mount!
  epistemic-federation-snapshot-sigma-cut!
  epistemic-federation-sigkill-hot-takeover!
  EmmuEpistemicFederationExports
  EnableEmmuEpistemicFederation)

(declare (block) (standard-bindings) (extended-bindings))

(def +fed-telemetry-slots+
  '((frames-sent-primary    . 0)
    (uc-ip-deflections      . 1)
    (tier0-zero-gpu-mounts  . 2)
    (l0-lemmas-installed    . 3)
    (tie-reanchor-waves     . 4)
    (byzantine-slashes      . 5)
    (firewall-drops         . 6)
    (sigkill-takeovers      . 7)))

(def default-epistemic-federation-telemetry-sink
  (make-still-telemetry-sink
    8
    '(fed-frames-sent-primary
      fed-uc-ip-deflections
      fed-tier0-zero-gpu-mounts
      fed-l0-lemmas-installed
      fed-tie-reanchor-waves
      fed-byzantine-slashes
      fed-firewall-drops
      fed-sigkill-takeovers)))

(def (%inc-fed-metric! (slot : :fixnum) (delta : :fixnum)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-epistemic-federation-telemetry-sink slot delta))
  (void))

(def (%ref-fed-metric (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-epistemic-federation-telemetry-sink slot)))
    s))

(def (epistemic-federation-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%ref-fed-metric (cdr kv))))
       +fed-telemetry-slots+))

(def (reset-epistemic-federation-metrics!) => :void
  (telemetry-sink-reset! default-epistemic-federation-telemetry-sink)
  (void))

(defstruct epistemic-federation-runtime
  ((firewall        : fed-firewall-state)
   (primary-ep      : blind-interconnect-endpoint)
   (escape-ep       : blind-interconnect-endpoint)
   (sgpt-runtime    : :t) ; optional `sgpt-plasticity-runtime` for Tier-0 L0 mounts
   (scratch-tx-buf  : :u8vector)
   (scratch-rx-buf  : :u8vector)
   (cq-tickets      : :u32vector)
   (cq-statuses     : :u32vector)
   (ticket-seq-af   : AtomicFxBox))
  final: #t)

(def (epistemic-federation-runtime-create
       (local-merkle : :integer)
       (local-layout : :fixnum)
       (local-vocab : :fixnum)
       (shared-key-lo : :fixnum)
       primary-provider: (primary-provider : :fixnum := +interconnect-prov-still-loopback+)
       shm-path:         (shm-path : :string := "")
       qp-limit:         (qp-limit : :fixnum := +interconnect-max-uc-qps+)
       sgpt-runtime:     (sgpt-rt : :t := #f)
       scratch-bytes:    (scratch-bytes : :fixnum := 65536)
       tau-cert-mnats:   (tau-cert-mnats : :fixnum := +fed-tau-cert-mnats+)
       eps-hw-milli:     (eps-hw-milli : :fixnum := +fed-default-eps-hw-milli+))
     => epistemic-federation-runtime
  (let* ((fw   (fed-firewall-create
                 local-merkle local-layout local-vocab shared-key-lo
                 tau-cert-mnats: tau-cert-mnats
                 eps-hw-milli: eps-hw-milli))
         (pep  (interconnect-open-endpoint! primary-provider shm-path qp-limit))
         (eep  (interconnect-open-endpoint! +interconnect-prov-ip-escape+ "" qp-limit))
         (sbuf (fxmax 4096 scratch-bytes)))
    (unless (and pep eep)
      (when pep (interconnect-ep-close! pep))
      (when eep (interconnect-ep-close! eep))
      (error "epistemic-federation-runtime-create: failed to open BlindInterconnectPortCap. endpoints"))
    (make-epistemic-federation-runtime
      fw pep eep sgpt-rt
      (##still-copy (make-u8vector sbuf 0))
      (##still-copy (make-u8vector sbuf 0))
      (##still-copy (make-u32vector 32 0))
      (##still-copy (make-u32vector 32 0))
      (make-atomic-fxbox 1))))

(def (epistemic-federation-runtime-close! (rt : epistemic-federation-runtime)) => :void
  (interconnect-ep-close! (epistemic-federation-runtime-primary-ep rt))
  (interconnect-ep-close! (epistemic-federation-runtime-escape-ep rt))
  (void))

(def (epistemic-federation-register-sort!
       (rt : epistemic-federation-runtime)
       (sort-id : :fixnum)
       (sort-name : :symbol)
       (verifier-fn : :procedure)) => :void
  (fed-register-envelope-sort!
    (epistemic-federation-runtime-firewall rt) sort-id sort-name verifier-fn))

;; Encodes `hdr + payload` into the `32 MiB` staging arena and posts a doorbell.
;; If the primary UC/shm endpoint drops, fills, or hits the `10-QP` TB5 ceiling,
;; idempotently deflects the frame onto the parallel IP-escape endpoint.
;; Returns `(values lane arena-offset frame-bytes ticket status)`.
(def (epistemic-federation-send-envelope!
       (rt : epistemic-federation-runtime)
       (peer-id : :symbol)
       (peer-slot : :fixnum)
       (slot-idx : :fixnum)
       (hdr : fed-envelope-hdr)
       (payload : :u8vector)
       (payload-off : :fixnum)
       (payload-len : :fixnum))
  (let* ((fw    (epistemic-federation-runtime-firewall rt))
         (bid   (fed-envelope-hdr-bucket-id hdr))
         (total (fx+ +fed-env-hdr-bytes+ payload-len))
         (sbuf  (let ((sb (epistemic-federation-runtime-scratch-tx-buf rt)))
                  (if (fx>= (u8vector-length sb) total)
                    sb
                    (make-u8vector total 0))))
         (n     (fed-encode-envelope-into!
                  sbuf 0 hdr payload payload-off payload-len
                  (fed-firewall-state-shared-key-lo fw))))
    (if (fx< n 0)
      (values 'encode-failed -1 0 0 -1)
      (let* ((tkt    (atomic-fxbox-fetch-add!
                       (epistemic-federation-runtime-ticket-seq-af rt) 1 (memory-order relaxed)))
             (off-uc (fed-arena-slot-offset bid slot-idx payload-len peer-slot #f))
             (pep    (epistemic-federation-runtime-primary-ep rt))
             (eep    (epistemic-federation-runtime-escape-ep rt))
             (deflect!
               (lambda ()
                 (let ((off-ip (fed-arena-slot-offset bid slot-idx payload-len peer-slot #t)))
                   (if (fx< off-ip 0)
                     (values 'arena-bounds-error -1 0 tkt -1)
                     (if (not (fed-deflect-uc-to-ip-escape!
                                fw peer-id (fed-envelope-hdr-seq-generation hdr)))
                       (values 'ip-escape-duplicate-suppressed off-ip n tkt +interconnect-status-ok+)
                       (begin
                         (interconnect-ep-write-slice! eep off-ip sbuf 0 n)
                         (let ((rc2 (interconnect-ep-post-doorbell! eep bid peer-slot off-ip n tkt)))
                           (%inc-fed-metric! 1 1)
                           (values 'ip-escape-deflected off-ip n tkt rc2)))))))))
        (if (fx< off-uc 0)
          (deflect!)
          (begin
            (interconnect-ep-write-slice! pep off-uc sbuf 0 n)
            (let ((rc (interconnect-ep-post-doorbell! pep bid peer-slot off-uc n tkt)))
              (if (fx= rc +interconnect-status-ok+)
                (let* ((tkts (epistemic-federation-runtime-cq-tickets rt))
                       (sts  (epistemic-federation-runtime-cq-statuses rt))
                       (hn   (interconnect-ep-harvest! pep 1 tkts sts))
                       (hst  (if (fx> hn 0) (u32vector-ref sts 0) +interconnect-status-ok+)))
                  (if (or (fx= hst +interconnect-status-uc-dropped+)
                          (fx= hst +interconnect-status-qp-cap-evict+)
                          (fx= hst +interconnect-status-ring-full+))
                    (deflect!)
                    (begin
                      (%inc-fed-metric! 0 1)
                      (values 'primary-ring off-uc n tkt hst))))
                (deflect!)))))))))

;; Reads a staged frame directly from the `32 MiB` arena, runs the Zero-Trust
;; Byzantine Ingress Firewall + live `LeanPoo` `attestDigest` & `closePending`,
;; and on verified `Tier-0` mount installs certified lemmas at `0` GPU waves
;; into the attached `(emmu +sgpt-plasticity)` `L0` Morphism TLB (when provided).
(def (epistemic-federation-receive-and-mount!
       (rt : epistemic-federation-runtime)
       (lane : :symbol)
       (arena-offset : :fixnum)
       (frame-bytes : :fixnum)
       (peer-id : :symbol)
       (local-step-risk : :fixnum)
       (cross-silicon-pen : :fixnum)
       (stake-bond : :fixnum)
       (ascent-ok? : :boolean)
       (observed-diff-milli : :fixnum)
       (margin-milli : :fixnum)
       lemma-key:        (lemma-key : :t := #f)
       lemma-fwht-lanes: (lemma-fwht-lanes : :t := #f)
       lemma-fn:         (lemma-fn : :t := #f)
       recertified-mask: (recertified-mask : :fixnum := +fed-full-obligation-mask+))
     => fed-ingress-verdict
  (let* ((ep  (if (eq? lane 'ip-escape-deflected)
                (epistemic-federation-runtime-escape-ep rt)
                (epistemic-federation-runtime-primary-ep rt)))
         (buf (let ((rb (epistemic-federation-runtime-scratch-rx-buf rt)))
                (if (fx>= (u8vector-length rb) frame-bytes)
                  rb
                  (make-u8vector frame-bytes 0))))
         (rd  (interconnect-ep-read-slice! ep arena-offset buf 0 frame-bytes)))
    (if (not (fx= rd 0))
      (begin
        (%inc-fed-metric! 6 1)
        (make-fed-ingress-verdict 'reject-drop #f 0 0 0 0 #f))
      (let* ((fw (epistemic-federation-runtime-firewall rt))
             (v  (fed-firewall-admit-frame!
                   fw peer-id buf 0 frame-bytes
                   local-step-risk cross-silicon-pen stake-bond
                   ascent-ok? observed-diff-milli margin-milli
                   recertified-mask: recertified-mask))
             (vs (fed-ingress-verdict-verdict v)))
        (cond
          ((eq? vs 'mount-tier0-zero-gpu)
           (%inc-fed-metric! 2 1)
           (let ((sgpt (epistemic-federation-runtime-sgpt-runtime rt)))
             (when (and sgpt (symbol? lemma-key) (vector? lemma-fwht-lanes) (procedure? lemma-fn))
               (sgpt-plasticity-runtime-install-morphism!
                 (:- sgpt sgpt-plasticity-runtime)
                 lemma-key
                 lemma-fwht-lanes
                 (:- (fed-ingress-verdict-effective-risk v) :fixnum)
                 lemma-fn
                 graduated?: #t)
               (%inc-fed-metric! 3 1))))
          ((eq? vs 'tie-reanchor-one-wave) (%inc-fed-metric! 4 1))
          ((eq? vs 'slash-byzantine)       (%inc-fed-metric! 5 1))
          (else                            (%inc-fed-metric! 6 1)))
        v))))

;; Writes an isomorphic $\Sigma_c^{(4)}$ cut-set slab into the inactive `Bucket-3`
;; Ping-Pong slot (`14 MiB` or `22 MiB`) of the live `32 MiB` staging arena.
(def (epistemic-federation-snapshot-sigma-cut!
       (rt : epistemic-federation-runtime)
       (peer-id : :symbol)
       (peer-slot : :fixnum)
       (sigma-slab : :u8vector)
       (slab-len : :fixnum)
       (risk-lcb-mnats : :fixnum)
       (lineage-cone-mask : :integer))
  (let* ((fw       (epistemic-federation-runtime-firewall rt))
         (cur-slot (atomic-fxbox-ref (fed-firewall-state-pingpong-slot-af fw) (memory-order acquire)))
         (cur-gen  (atomic-fxbox-ref (fed-firewall-state-pingpong-gen-af fw) (memory-order acquire)))
         (nxt-slot (if (fx= (fxand cur-slot 1) 0) 1 0))
         (nxt-gen  (fx+ cur-gen 1))
         (hdr      (make-fed-envelope-hdr
                     +fed-env-magic+ +fed-abi-version+
                     +fed-sort-isomorphic+ 3 +fed-kind-sigma-cut+ slab-len
                     (fed-firewall-state-local-merkle fw)
                     (fed-firewall-state-local-layout fw)
                     (fed-firewall-state-local-vocab fw)
                     nxt-gen risk-lcb-mnats #f #t 0 0 lineage-cone-mask)))
    (let-values (((lane off fbytes _tkt _st)
                  (epistemic-federation-send-envelope!
                    rt peer-id peer-slot nxt-slot hdr sigma-slab 0 slab-len)))
      (if (or (eq? lane 'primary-ring) (eq? lane 'ip-escape-deflected))
        (begin
          (fed-firewall-commit-pingpong-slot! fw nxt-slot nxt-gen)
          (values #t nxt-slot off fbytes nxt-gen))
        (values #f cur-slot -1 0 cur-gen)))))

;; Recovers a `SIGKILL`-crashed peer's intact `Bucket-3` Ping-Pong $\Sigma_c^{(4)}$
;; cut-set directly from the surviving `32 MiB` staging arena.
(def (epistemic-federation-sigkill-hot-takeover!
       (rt : epistemic-federation-runtime)
       (crashed-peer-id : :symbol)
       (recovered-active-slot : :fixnum)
       (recovered-gen : :integer)
       (frame-bytes : :fixnum)
       (tail-tokens : :fixnum)
       (stake-bond : :fixnum))
  (let* ((fw       (epistemic-federation-runtime-firewall rt))
         (local-gn (atomic-fxbox-ref (fed-firewall-state-pingpong-gen-af fw) (memory-order acquire))))
    (let-values (((plan-ok? next-slot next-gen)
                  (fed-plan-sigkill-takeover recovered-active-slot recovered-gen local-gn tail-tokens)))
      (if (not plan-ok?)
        (values #f 0 0 (make-fed-ingress-verdict 'reject-drop #f 0 0 0 0 #f) #f)
        (let* ((slot-off (fed-bucket-base-offset 3))
               (act-off  (fx+ slot-off (fx* (fxand recovered-active-slot 1) 8388608)))
               (v        (epistemic-federation-receive-and-mount!
                           rt 'primary-ring act-off frame-bytes crashed-peer-id
                           0 0 stake-bond #t 0 100)))
          (if (not (fed-ingress-verdict-mounted? v))
            (values #f next-slot next-gen v #f)
            (let* ((plen (fx- frame-bytes +fed-env-hdr-bytes+))
                   (out  (make-u8vector (fxmax 0 plen) 0)))
              (when (fx> plen 0)
                (interconnect-ep-read-slice!
                  (epistemic-federation-runtime-primary-ep rt)
                  (fx+ act-off +fed-env-hdr-bytes+) out 0 plen))
              (fed-firewall-commit-pingpong-slot! fw next-slot (:- next-gen :fixnum))
              (%inc-fed-metric! 7 1)
              (values #t next-slot next-gen v out))))))))

(def EmmuEpistemicFederationExports
  (.o (feature := 'epistemic-federation)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/epistemic-federation/interface)
      (engine-proto := EpistemicFederationEngine.)
      (create-runtime := epistemic-federation-runtime-create)
      (close-runtime! := epistemic-federation-runtime-close!)
      (register-envelope-sort! := epistemic-federation-register-sort!)
      (send-envelope! := epistemic-federation-send-envelope!)
      (receive-and-mount! := epistemic-federation-receive-and-mount!)
      (snapshot-sigma-cut! := epistemic-federation-snapshot-sigma-cut!)
      (sigkill-hot-takeover! := epistemic-federation-sigkill-hot-takeover!)
      (metrics := epistemic-federation-metrics)))

(def (EnableEmmuEpistemicFederation (inherited :~ object?))
  (.o (:: self inherited)
      (epistemic-federation := EmmuEpistemicFederationExports)))
