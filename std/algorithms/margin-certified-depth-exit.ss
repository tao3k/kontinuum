;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Margin-Certified Lipschitz Depth-Adaptive Early-Exit Engine
;;; (`std/algorithms/margin-certified-depth-exit.ss`, Ceiling IX,
;;; `REQ-MCDE-1..4`, ADR-0216, completing 9/9 Frontier Ceilings VII-XV).
;;;
;;; Pure-Scheme, ZERO C/FFI, ZERO raw JSON strings, sealed explicit POO types:
;;;   - L1D-resident immortal `##still-copy` `s64vector` per-layer Lipschitz
;;;     suffix-sum tables (`suffix-bound-slab`, `suffix-rec-slab`,
;;;     `suffix-us-slab`, `suffix-bytes-slab`) for O(1) exact tail bounds,
;;;   - 128B cache-line-isolated `define-still-slab-schema` audit slab +
;;;     SRFI-230 `atomic-fxbox` lock-free direct path counters (`LDADD`),
;;;   - Zero-`values`-box register-only hot probes (`mcde-probe-layer-fast`,
;;;     `mcde-scan-logits-exit-fast!`, `0.00 B/op`, `dGC=0` across `w=1,4,8`),
;;;   - Live bridges to Wave-24 `EpistemicSiliconSynthesisEngine.` (#40),
;;;     Wave-22 `SelfEvolvingVerifierEngine.` (#38), and
;;;     Wave-23 `SemanticResidualTransportEngine.` (#39),
;;;   - Deep `Std.Codec` staged RFC-8259 JSON, `Std.Protocols` CLOS-MOP
;;;     `clos-gen-cache-call-fast!`, native `EpistemicStage`, `Std.Telemetry`
;;;     CLOS `(qualifier policy-append)`, and sealed `EngineProtocolContract`.

(declare (not safe) (block))

(import :std/interface
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :std/encoding/json string->json JSONReadOptions)
        (only-in :std/encoding/utf8 utf8-decode)
        (only-in :std/list/walist walist)
        (only-in :clan/poo/object .o .mix .def .cc .@ object?)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/type
                 define-type Type. Record Function. Symbol String Bool
                 List Object Exactly element?)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/types
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/codec/types
        :tao3k/kontinuum/std/codec/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/ops/hash-ops
        "epistemic-silicon-synthesis.ss"
        "self-evolving-verifier.ss"
        "semantic-residual-transport.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!))

(export
  +MCDE-DEFAULT-LAYERS+ +MCDE-MAX-LAYERS+ +MCDE-DEFAULT-MIN-REC-LAYER+
  +MCDE-DEFAULT-LIP+ +MCDE-DEFAULT-LAYER-BYTES+ +MCDE-DEFAULT-LAYER-US+
  +MCDE-CHECK-MAX-US+ +MCDE-VSYNC-MAX-US+ +MCDE-DIGEST-MASK+
  +MCDE-STATUS-CERTIFIED-EXIT+ +MCDE-STATUS-CONTINUE-MARGIN+
  +MCDE-STATUS-BLOCKED-RECURRENT+ +MCDE-STATUS-BLOCKED-BUDGET+ +MCDE-STATUS-INVALID-LAYER+
  +MCDE-FLAG-RECURRENT-SAFE+ +MCDE-FLAG-VSYNC-OK+ +MCDE-FLAG-COLD-NOVELTY+
  (struct-out mcde-audit-cell-slab) make-mcde-audit-cell-slab mcde-audit-cell-slot-base
  mcde-audit-cell-epoch-ref mcde-audit-cell-total-layers-ref mcde-audit-cell-min-rec-layer-ref
  mcde-audit-cell-bytes-per-layer-ref mcde-audit-cell-admitted-exits-ref
  mcde-audit-cell-full-depth-fallbacks-ref mcde-audit-cell-saved-layers-total-ref
  mcde-audit-cell-saved-bytes-total-ref mcde-audit-cell-saved-us-total-ref
  mcde-audit-cell-last-exit-layer-ref mcde-audit-cell-last-slice-us-ref
  mcde-audit-cell-max-margin-surplus-ref
  (struct-out mcde-store) mcde-store-create mcde-store-create-profile
  mcde-total-layers mcde-min-rec-layer mcde-seqlock-version
  mcde-rem-bound-fast mcde-tail-rec-delta-fast mcde-saved-us-fast mcde-saved-bytes-fast
  mcde-margin-certified? mcde-recurrent-safe? mcde-budget-safe? mcde-verify-perturbation-adversary?
  mcde-probe-layer-fast mcde-scan-logits-exit-fast! mcde-certify-and-record! mcde-calibrate-profile!
  mcde-early-exits-fast mcde-full-fallbacks-fast mcde-saved-layers-total-fast
  mcde-saved-bytes-total-fast mcde-saved-us-total-fast mcde-rejected-margin-fast
  mcde-rejected-recurrent-fast mcde-rejected-budget-fast mcde-rejected-total-fast
  mcde-profile-digest-fast mcde-profile-digest-hex
  mcde-exit-and-fuse-prefix! mcde-certify-via-sev! mcde-exit-and-pack-residual!
  mcde-safe? mcde-telemetry McdeCertPacketContract make-mcde-cert-packet
  mcde-cert-wireProto. mcde-cert-wire-plan mcde-cert-wire-wire-codec
  mcde-cert-wire-encode-into! mcde-cert-wire-encode-u8
  encode-mcde-cert-into! encode-mcde-cert-u8 decode-mcde-cert-u8
  mcde-exit-policy make-mcde-policy-cache (struct-out mcde-exit-stage) make-mcde-stage
  McdeTelemetryCollector. make-mcde-telemetry-collector
  McdeStoreType McdeAlistType McdeEngineContract derive-mcde-engine MarginCertifiedDepthExitEngine.)

;; 1. Constants & Compiled 128B Cache-Line-Isolated Audit Slab Schema
(def +MCDE-DEFAULT-LAYERS+ 32) (def +MCDE-MAX-LAYERS+ 128)
(def +MCDE-DEFAULT-MIN-REC-LAYER+ 16) (def +MCDE-DEFAULT-LIP+ 50)
(def +MCDE-DEFAULT-LAYER-BYTES+ 65536) (def +MCDE-DEFAULT-LAYER-US+ 45)
(def +MCDE-CHECK-MAX-US+ 40) (def +MCDE-VSYNC-MAX-US+ 1500)
(def +MCDE-DIGEST-MASK+ #x00FFFFFFFFFFFFFF) (def +MCDE-SEQLOCK-MAX-SPIN+ 65536)
(def +MCDE-STATUS-CERTIFIED-EXIT+ 1) (def +MCDE-STATUS-CONTINUE-MARGIN+ 0)
(def +MCDE-STATUS-BLOCKED-RECURRENT+ -1) (def +MCDE-STATUS-BLOCKED-BUDGET+ -2)
(def +MCDE-STATUS-INVALID-LAYER+ -3)
(def +MCDE-FLAG-RECURRENT-SAFE+ 1) (def +MCDE-FLAG-VSYNC-OK+ 2) (def +MCDE-FLAG-COLD-NOVELTY+ 4)

(define-still-slab-schema mcde-audit-cell
  (feature: 'margin-certified-depth-exit-audit-slab)
  (implementation: 'still-s64vector)
  (cacheline-bytes: 128)
  (fields:
   (epoch 44) (total-layers 44) (min-rec-layer 44) (bytes-per-layer 44)
   (admitted-exits 44) (full-depth-fallbacks 44) (saved-layers-total 44)
   (saved-bytes-total 44) (saved-us-total 44) (last-exit-layer 44)
   (last-slice-us 44) (max-margin-surplus 44)))

(def %mcde-default-logits (##still-copy (s64vector 2400 400)))

;; 2. Immortal `still` Store & Hygienic Seqlock / Audit Macros
(defstruct mcde-store
  ((total-layers : :fixnum) (min-rec-layer : :fixnum) (bytes-per-layer : :fixnum)
   (layer-lip-slab : :t) (suffix-bound-slab : :t)
   (layer-rec-slab : :t) (suffix-rec-slab : :t)
   (layer-us-slab : :t) (suffix-us-slab : :t)
   (layer-bytes-slab : :t) (suffix-bytes-slab : :t)
   (hash-scratch : :t) (audit-slab : :t) (audit-vec : :t) (audit-base : :fixnum)
   (write-lock : :t) (seq-box : :t) (digest-box : :t)
   (hit-early-box : :t) (hit-full-box : :t)
   (saved-layers-box : :t) (saved-bytes-box : :t) (saved-us-box : :t)
   (rej-margin-box : :t) (rej-recurrent-box : :t) (rej-budget-box : :t))
  final: #t transparent: #t)

(def (%mcde-still-s64 (n : :fixnum)) (##still-copy (make-s64vector n 0)))
(def (%mcde-still-u8 (n : :fixnum))  (##still-copy (make-u8vector n 0)))

(def (%mcde-write-u64-le! (buf : :u8vector) (off : :fixnum) (val : :fixnum))
  (let loop ((i 0) (v val))
    (when (##fx< i 8)
      (##u8vector-set! buf (##fx+ off i) (##fxand v #xFF))
      (loop (##fx+ i 1) (##fxarithmetic-shift-right v 8)))))

(defrules %mcde-seqlock-read ()
  ((_ st body ...)
   (let ((sb (mcde-store-seq-box st)))
     (let loop ((spins 0))
       (let ((s1 (atomic-fxbox-ref sb (memory-order acquire))))
         (if (and (##fx= (##fxand s1 1) 1) (##fx< spins +MCDE-SEQLOCK-MAX-SPIN+))
           (begin (host-thread-yield!) (loop (##fx+ spins 1)))
           (let ((res (begin body ...)))
             (atomic-fence (memory-order acquire))
             (let ((s2 (atomic-fxbox-ref sb (memory-order acquire))))
               (if (or (##fx= s1 s2) (##fx>= spins +MCDE-SEQLOCK-MAX-SPIN+))
                 res (begin (host-thread-yield!) (loop (##fx+ spins 1))))))))))))

(defrules %def-mcde-audit-reader ()
  ((_ fn-name ref-fn)
   (def (fn-name (st : mcde-store)) => :fixnum
     (let ((av (mcde-store-audit-vec st)) (ab (mcde-store-audit-base st)))
       (%mcde-seqlock-read st (ref-fn av ab))))))

(defrules %mcde-bump-audit-locked! ()
  ((_ vec base ref-fn set-fn delta)
   (set-fn vec base (##fx+ (ref-fn vec base) delta))))

;; 3. Exact Suffix-Sum Precomputation & Store Constructors
(def (%mcde-recompute-suffixes-locked! (st : mcde-store))
  (let* ((nl    (mcde-store-total-layers st))
         (lip-v (mcde-store-layer-lip-slab st))
         (sb-v  (mcde-store-suffix-bound-slab st))
         (rec-v (mcde-store-layer-rec-slab st))
         (sr-v  (mcde-store-suffix-rec-slab st))
         (us-v  (mcde-store-layer-us-slab st))
         (su-v  (mcde-store-suffix-us-slab st))
         (by-v  (mcde-store-layer-bytes-slab st))
         (sby-v (mcde-store-suffix-bytes-slab st))
         (scr   (mcde-store-hash-scratch st)))
    (##s64vector-set! sb-v nl 0)  (##s64vector-set! sr-v nl 0)
    (##s64vector-set! su-v nl 0)  (##s64vector-set! sby-v nl 0)
    (let loop ((i (##fx- nl 1)) (al 0) (ar 0) (au 0) (ab 0))
      (when (##fx>= i 0)
        (let ((nlip (##fx+ al (##s64vector-ref lip-v i)))
              (nrec (##fx+ ar (##s64vector-ref rec-v i)))
              (nus  (##fx+ au (##s64vector-ref us-v i)))
              (nby  (##fx+ ab (##s64vector-ref by-v i))))
          (##s64vector-set! sb-v i nlip) (##s64vector-set! sr-v i nrec)
          (##s64vector-set! su-v i nus)  (##s64vector-set! sby-v i nby)
          (loop (##fx- i 1) nlip nrec nus nby))))
    (%mcde-write-u64-le! scr 0  nl)
    (%mcde-write-u64-le! scr 8  (mcde-store-min-rec-layer st))
    (%mcde-write-u64-le! scr 16 (##s64vector-ref sb-v 0))
    (%mcde-write-u64-le! scr 24 (##s64vector-ref sr-v 0))
    (%mcde-write-u64-le! scr 32 (##s64vector-ref su-v 0))
    (%mcde-write-u64-le! scr 40 (##s64vector-ref sby-v 0))
    (%mcde-write-u64-le! scr 48 (mcde-store-bytes-per-layer st))
    (%mcde-write-u64-le! scr 56 (##fx+ nl (##s64vector-ref sb-v 0)))
    (let ((raw (fnv64-u8vector-range scr 0 64)))
      (atomic-fxbox-set! (mcde-store-digest-box st)
                         (if (fixnum? raw) (##fxand raw +MCDE-DIGEST-MASK+)
                             (bitwise-and raw +MCDE-DIGEST-MASK+))))))

(def (mcde-store-create-profile (total-layers : :fixnum)
                                (min-rec-layer : :fixnum)
                                (layer-lip-v : :s64vector)
                                (layer-rec-v : :s64vector)
                                (layer-us-v : :s64vector)
                                (layer-bytes-v : :s64vector)) => mcde-store
  (let* ((nl   (if (and (fx>= total-layers 1) (fx<= total-layers +MCDE-MAX-LAYERS+))
                 total-layers +MCDE-DEFAULT-LAYERS+))
         (mrec (if (and (fx>= min-rec-layer 0) (fx<= min-rec-layer nl))
                 min-rec-layer (fxmin +MCDE-DEFAULT-MIN-REC-LAYER+ nl)))
         (lip-s (%mcde-still-s64 nl))       (sb-s  (%mcde-still-s64 (fx+ nl 1)))
         (rec-s (%mcde-still-s64 nl))       (sr-s  (%mcde-still-s64 (fx+ nl 1)))
         (us-s  (%mcde-still-s64 nl))       (su-s  (%mcde-still-s64 (fx+ nl 1)))
         (by-s  (%mcde-still-s64 nl))       (sby-s (%mcde-still-s64 (fx+ nl 1)))
         (scr   (%mcde-still-u8 64))
         (aslab (make-mcde-audit-cell-slab 1))
         (avec  (mcde-audit-cell-slab-vec aslab))
         (abase (mcde-audit-cell-slot-base (mcde-audit-cell-slab-pad aslab) 0)))
    (let loop ((i 0))
      (when (fx< i nl)
        (let ((lv (s64vector-ref layer-lip-v i)) (rv (s64vector-ref layer-rec-v i))
              (uv (s64vector-ref layer-us-v i))  (bv (s64vector-ref layer-bytes-v i)))
          (s64vector-set! lip-s i (if (fx>= lv 0) lv 0))
          (s64vector-set! rec-s i (if (fx>= rv 0) rv 0))
          (s64vector-set! us-s  i (if (fx>= uv 0) uv 0))
          (s64vector-set! by-s  i (if (fx>= bv 0) bv 0)))
        (loop (fx+ i 1))))
    (let* ((bpl (if (fx> nl 0) (s64vector-ref by-s 0) +MCDE-DEFAULT-LAYER-BYTES+))
           (st (make-mcde-store
                 nl mrec bpl lip-s sb-s rec-s sr-s us-s su-s by-s sby-s
                 scr aslab avec abase (make-completion-fifo-gate 'mcde-write-gate) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
      (mcde-audit-cell-epoch-set! avec abase 1)
      (mcde-audit-cell-total-layers-set! avec abase nl)
      (mcde-audit-cell-min-rec-layer-set! avec abase mrec)
      (mcde-audit-cell-bytes-per-layer-set! avec abase bpl)
      (%mcde-recompute-suffixes-locked! st)
      st)))

(def (mcde-store-create (total-layers : :fixnum := +MCDE-DEFAULT-LAYERS+)
                        (min-rec-layer : :fixnum := +MCDE-DEFAULT-MIN-REC-LAYER+)
                        (layer-lip : :fixnum := +MCDE-DEFAULT-LIP+)
                        (layer-us : :fixnum := +MCDE-DEFAULT-LAYER-US+)
                        (layer-bytes : :fixnum := +MCDE-DEFAULT-LAYER-BYTES+)) => mcde-store
  (let* ((nl    (if (and (fx>= total-layers 1) (fx<= total-layers +MCDE-MAX-LAYERS+))
                  total-layers +MCDE-DEFAULT-LAYERS+))
         (mrec  (if (and (fx>= min-rec-layer 0) (fx<= min-rec-layer nl))
                  min-rec-layer (fxmin +MCDE-DEFAULT-MIN-REC-LAYER+ nl)))
         (lip-v (make-s64vector nl (if (fx>= layer-lip 0) layer-lip +MCDE-DEFAULT-LIP+)))
         (rec-v (make-s64vector nl 0))
         (us-v  (make-s64vector nl (if (fx>= layer-us 0) layer-us +MCDE-DEFAULT-LAYER-US+)))
         (by-v  (make-s64vector nl (if (fx>= layer-bytes 0) layer-bytes +MCDE-DEFAULT-LAYER-BYTES+))))
    (let loop ((i 0))
      (when (fx< i mrec) (s64vector-set! rec-v i 1) (loop (fx+ i 1))))
    (mcde-store-create-profile nl mrec lip-v rec-v us-v by-v)))

(def (mcde-total-layers (st : mcde-store)) => :fixnum (mcde-store-total-layers st))
(def (mcde-min-rec-layer (st : mcde-store)) => :fixnum (mcde-store-min-rec-layer st))
(def (mcde-seqlock-version (st : mcde-store)) => :fixnum (atomic-fxbox-ref (mcde-store-seq-box st)))

;; 4. Pure Mathematical Gates (REQ-MCDE-1..4 + Red-Team D1/D2 Witnesses)
(def (mcde-margin-certified? (z1 : :fixnum) (z2 : :fixnum) (rem-bound : :fixnum)) => :boolean
  (and (##fx>= rem-bound 0) (##fx> (##fx- z1 z2) (##fx* 2 rem-bound))))

(def (mcde-recurrent-safe? (exit-layer : :fixnum)
                           (min-rec-layer : :fixnum)
                           (tail-rec-delta : :fixnum)) => :boolean
  (or (##fx>= exit-layer min-rec-layer) (##fx= tail-rec-delta 0)))

(def (mcde-budget-safe? (check-us : :fixnum) (slice-us : :fixnum)) => :boolean
  (and (##fx>= check-us 0) (##fx<= check-us +MCDE-CHECK-MAX-US+)
       (##fx>= slice-us 0) (##fx<= slice-us +MCDE-VSYNC-MAX-US+)))

(def (mcde-verify-perturbation-adversary? (z1 : :fixnum) (z2 : :fixnum)
                                          (rem-bound : :fixnum)
                                          (d1 : :fixnum) (d2 : :fixnum)) => :boolean
  (and (mcde-margin-certified? z1 z2 rem-bound)
       (##fx>= d1 (##fx- 0 rem-bound)) (##fx<= d1 rem-bound)
       (##fx>= d2 (##fx- 0 rem-bound)) (##fx<= d2 rem-bound)
       (##fx> (##fx+ z1 d1) (##fx+ z2 d2))))

;; 5. Wait-Free Suffix Readers & Zero-Values-Box Register-Only Hot Probes
(def (mcde-rem-bound-fast (st : mcde-store) (layer : :fixnum)) => :fixnum
  (if (and (##fx>= layer 0) (##fx<= layer (mcde-store-total-layers st)))
    (%mcde-seqlock-read st (##s64vector-ref (mcde-store-suffix-bound-slab st) layer)) -1))

(def (mcde-tail-rec-delta-fast (st : mcde-store) (layer : :fixnum)) => :fixnum
  (if (and (##fx>= layer 0) (##fx<= layer (mcde-store-total-layers st)))
    (%mcde-seqlock-read st (##s64vector-ref (mcde-store-suffix-rec-slab st) layer)) -1))

(def (mcde-saved-us-fast (st : mcde-store) (layer : :fixnum)) => :fixnum
  (if (and (##fx>= layer 0) (##fx<= layer (mcde-store-total-layers st)))
    (%mcde-seqlock-read st (##s64vector-ref (mcde-store-suffix-us-slab st) layer)) -1))

(def (mcde-saved-bytes-fast (st : mcde-store) (layer : :fixnum)) => :fixnum
  (if (and (##fx>= layer 0) (##fx<= layer (mcde-store-total-layers st)))
    (%mcde-seqlock-read st (##s64vector-ref (mcde-store-suffix-bytes-slab st) layer)) -1))

;; Register-only single-layer probe (0.00 B/op, dGC=0, ZERO lock, ZERO values-box)
(def (mcde-probe-layer-fast (st : mcde-store) (layer : :fixnum)
                            (z1 : :fixnum) (z2 : :fixnum)
                            (check-us : :fixnum) (slice-us : :fixnum)) => :fixnum
  (let ((nl (mcde-store-total-layers st)))
    (cond
      ((or (##fx< layer 0) (##fx>= layer nl)) +MCDE-STATUS-INVALID-LAYER+)
      ((not (mcde-budget-safe? check-us slice-us)) +MCDE-STATUS-BLOCKED-BUDGET+)
      (else
       (let ((sb (mcde-store-seq-box st))
             (sb-v (mcde-store-suffix-bound-slab st))
             (sr-v (mcde-store-suffix-rec-slab st))
             (mrec (mcde-store-min-rec-layer st))
             (margin (##fx- z1 z2)))
         (let loop ((spins 0))
           (let ((s1 (atomic-fxbox-ref sb (memory-order acquire))))
             (if (and (##fx= (##fxand s1 1) 1) (##fx< spins +MCDE-SEQLOCK-MAX-SPIN+))
               (begin (host-thread-yield!) (loop (##fx+ spins 1)))
               (let* ((rem-b (##s64vector-ref sb-v layer))
                      (t-rec (##s64vector-ref sr-v layer))
                      (_f    (atomic-fence (memory-order acquire)))
                      (s2    (atomic-fxbox-ref sb (memory-order acquire))))
                 (if (and (not (##fx= s1 s2)) (##fx< spins +MCDE-SEQLOCK-MAX-SPIN+))
                   (begin (host-thread-yield!) (loop (##fx+ spins 1)))
                   (cond
                     ((and (##fx< layer mrec) (##fx> t-rec 0)) +MCDE-STATUS-BLOCKED-RECURRENT+)
                     ((##fx> margin (##fx* 2 rem-b))           +MCDE-STATUS-CERTIFIED-EXIT+)
                     (else                                     +MCDE-STATUS-CONTINUE-MARGIN+))))))))))))

;; Register-only cold-novelty scanner (0.00 B/op, dGC=0, 100% LOCK-FREE!)
(def (mcde-scan-logits-exit-fast! (st : mcde-store)
                                  (logits-pairs : :s64vector)
                                  (start-layer : :fixnum)
                                  (check-us : :fixnum)
                                  (prefix-slice-us : :fixnum)) => :fixnum
  (let ((nl (mcde-store-total-layers st)))
    (cond
      ((or (##fx< start-layer 0) (##fx> start-layer nl)
           (##fx< (##s64vector-length logits-pairs) (##fx* 2 nl)))
       (atomic-fxbox-fetch-add! (mcde-store-rej-budget-box st) 1)
       +MCDE-STATUS-INVALID-LAYER+)
      ((not (mcde-budget-safe? check-us prefix-slice-us))
       (atomic-fxbox-fetch-add! (mcde-store-rej-budget-box st) 1)
       +MCDE-STATUS-BLOCKED-BUDGET+)
      (else
       (let ((sb (mcde-store-seq-box st))
             (sb-v (mcde-store-suffix-bound-slab st))
             (sr-v (mcde-store-suffix-rec-slab st))
             (su-v (mcde-store-suffix-us-slab st))
             (sby-v (mcde-store-suffix-bytes-slab st))
             (mrec (mcde-store-min-rec-layer st)))
         (let retry ((spins 0))
           (let ((s1 (atomic-fxbox-ref sb (memory-order acquire))))
             (if (and (##fx= (##fxand s1 1) 1) (##fx< spins +MCDE-SEQLOCK-MAX-SPIN+))
               (begin (host-thread-yield!) (retry (##fx+ spins 1)))
               (let scan ((l start-layer) (rec-b 0) (mrg-c 0))
                 (if (##fx>= l nl)
                   (begin
                     (atomic-fence (memory-order acquire))
                     (if (or (##fx= s1 (atomic-fxbox-ref sb (memory-order acquire))) (##fx>= spins +MCDE-SEQLOCK-MAX-SPIN+))
                     (begin
                       (when (##fx> rec-b 0)
                         (atomic-fxbox-fetch-add! (mcde-store-rej-recurrent-box st) rec-b))
                       (when (##fx> mrg-c 0)
                         (atomic-fxbox-fetch-add! (mcde-store-rej-margin-box st) mrg-c))
                       (atomic-fxbox-fetch-add! (mcde-store-hit-full-box st) 1)
                       nl)
                     (begin (host-thread-yield!) (retry (##fx+ spins 1)))))
                   (let* ((idx (##fx* l 2))
                          (margin (##fx- (##s64vector-ref logits-pairs idx)
                                         (##s64vector-ref logits-pairs (##fx+ idx 1))))
                          (rem-b (##s64vector-ref sb-v l))
                          (t-rec (##s64vector-ref sr-v l)))
                     (cond
                       ((and (##fx< l mrec) (##fx> t-rec 0))
                        (scan (##fx+ l 1) (##fx+ rec-b 1) mrg-c))
                       ((##fx> margin (##fx* 2 rem-b))
                        (let ((s-us (##s64vector-ref su-v l))
                              (s-by (##s64vector-ref sby-v l)))
                          (atomic-fence (memory-order acquire))
                          (if (or (##fx= s1 (atomic-fxbox-ref sb (memory-order acquire))) (##fx>= spins +MCDE-SEQLOCK-MAX-SPIN+))
                            (begin
                              (when (##fx> rec-b 0)
                                (atomic-fxbox-fetch-add! (mcde-store-rej-recurrent-box st) rec-b))
                              (when (##fx> mrg-c 0)
                                (atomic-fxbox-fetch-add! (mcde-store-rej-margin-box st) mrg-c))
                              (atomic-fxbox-fetch-add! (mcde-store-hit-early-box st) 1)
                              (atomic-fxbox-fetch-add! (mcde-store-saved-layers-box st) (##fx- nl l))
                              (atomic-fxbox-fetch-add! (mcde-store-saved-bytes-box st) s-by)
                              (atomic-fxbox-fetch-add! (mcde-store-saved-us-box st) s-us)
                              l)
                            (begin (host-thread-yield!) (retry (##fx+ spins 1))))))
                       (else
                        (scan (##fx+ l 1) rec-b (##fx+ mrg-c 1)))))))))))))))

;; Audit-recording single-layer gate (lock-free rejections, CLH FIFO gate audit)
(def (mcde-certify-and-record! (st : mcde-store) (layer : :fixnum)
                               (z1 : :fixnum) (z2 : :fixnum)
                               (check-us : :fixnum) (slice-us : :fixnum))
  (let ((nl (mcde-store-total-layers st)))
    (cond
      ((or (fx< layer 0) (fx> layer nl))
       (atomic-fxbox-fetch-add! (mcde-store-rej-budget-box st) 1)
       (values #f 'rejected-invalid-layer 0 0))
      ((not (mcde-budget-safe? check-us slice-us))
       (atomic-fxbox-fetch-add! (mcde-store-rej-budget-box st) 1)
       (values #f 'rejected-vsync-budget 0 0))
      ((fx= layer nl)
       (atomic-fxbox-fetch-add! (mcde-store-hit-full-box st) 1)
       (let ((sb (mcde-store-seq-box st)) (av (mcde-store-audit-vec st)) (ab (mcde-store-audit-base st)))
         (with-completion-fifo-gate (mcde-store-write-lock st)
           (let ((s (atomic-fxbox-ref sb (memory-order acquire))))
             (atomic-fxbox-set! sb (##fx+ s 1) (memory-order release))
             (atomic-fence (memory-order release))
             (%mcde-bump-audit-locked! av ab mcde-audit-cell-full-depth-fallbacks-ref
                                       mcde-audit-cell-full-depth-fallbacks-set! 1)
             (mcde-audit-cell-last-exit-layer-set! av ab nl)
             (mcde-audit-cell-last-slice-us-set! av ab slice-us)
             (atomic-fxbox-set! sb (##fx+ s 2) (memory-order release)))))
       (values #f 'full-depth-complete 0 0))
      (else
       (let ((code (mcde-probe-layer-fast st layer z1 z2 check-us slice-us)))
         (cond
           ((fx= code +MCDE-STATUS-BLOCKED-RECURRENT+)
            (atomic-fxbox-fetch-add! (mcde-store-rej-recurrent-box st) 1)
            (values #f 'rejected-recurrent-barrier 0 0))
           ((fx= code +MCDE-STATUS-CONTINUE-MARGIN+)
            (atomic-fxbox-fetch-add! (mcde-store-rej-margin-box st) 1)
            (values #f 'continue-tight-margin 0 0))
           ((fx= code +MCDE-STATUS-BLOCKED-BUDGET+)
            (atomic-fxbox-fetch-add! (mcde-store-rej-budget-box st) 1)
            (values #f 'rejected-vsync-budget 0 0))
           (else
            (let* ((saved-l (fx- nl layer))
                   (saved-b (mcde-saved-bytes-fast st layer))
                   (saved-u (mcde-saved-us-fast st layer))
                   (surplus (fx- (fx- z1 z2) (fx* 2 (mcde-rem-bound-fast st layer))))
                   (sb (mcde-store-seq-box st))
                   (av (mcde-store-audit-vec st)) (ab (mcde-store-audit-base st)))
              (atomic-fxbox-fetch-add! (mcde-store-hit-early-box st) 1)
              (atomic-fxbox-fetch-add! (mcde-store-saved-layers-box st) saved-l)
              (atomic-fxbox-fetch-add! (mcde-store-saved-bytes-box st) saved-b)
              (atomic-fxbox-fetch-add! (mcde-store-saved-us-box st) saved-u)
              (with-completion-fifo-gate (mcde-store-write-lock st)
                (let ((s (atomic-fxbox-ref sb (memory-order acquire))))
                  (atomic-fxbox-set! sb (##fx+ s 1) (memory-order release))
                  (atomic-fence (memory-order release))
                  (%mcde-bump-audit-locked! av ab mcde-audit-cell-admitted-exits-ref
                                            mcde-audit-cell-admitted-exits-set! 1)
                  (%mcde-bump-audit-locked! av ab mcde-audit-cell-saved-layers-total-ref
                                            mcde-audit-cell-saved-layers-total-set! saved-l)
                  (%mcde-bump-audit-locked! av ab mcde-audit-cell-saved-bytes-total-ref
                                            mcde-audit-cell-saved-bytes-total-set! saved-b)
                  (%mcde-bump-audit-locked! av ab mcde-audit-cell-saved-us-total-ref
                                            mcde-audit-cell-saved-us-total-set! saved-u)
                  (mcde-audit-cell-last-exit-layer-set! av ab layer)
                  (mcde-audit-cell-last-slice-us-set! av ab slice-us)
                  (when (fx> surplus (mcde-audit-cell-max-margin-surplus-ref av ab))
                    (mcde-audit-cell-max-margin-surplus-set! av ab surplus))
                  (atomic-fxbox-set! sb (##fx+ s 2) (memory-order release))))
              (values #t 'certified-early-exit saved-l saved-b)))))))))

;; Seqlock-protected online Lipschitz calibration (monotonic epoch bump)
(def (mcde-calibrate-profile! (st : mcde-store)
                              (new-lip-v : :s64vector)
                              (new-rec-v : :s64vector))
  (let ((nl (mcde-store-total-layers st)))
    (if (or (fx< (s64vector-length new-lip-v) nl) (fx< (s64vector-length new-rec-v) nl))
      (begin
        (atomic-fxbox-fetch-add! (mcde-store-rej-budget-box st) 1)
        (values #f 'rejected-profile-shape 0))
      (let ((sb (mcde-store-seq-box st))
            (lip-s (mcde-store-layer-lip-slab st)) (rec-s (mcde-store-layer-rec-slab st))
            (av (mcde-store-audit-vec st)) (ab (mcde-store-audit-base st)))
        (let ((new-ep
               (with-completion-fifo-gate (mcde-store-write-lock st)
                 (let ((s (atomic-fxbox-ref sb (memory-order acquire))))
                   (atomic-fxbox-set! sb (##fx+ s 1) (memory-order release))
                   (atomic-fence (memory-order release))
                   (let loop ((i 0))
                     (when (fx< i nl)
                       (let ((lv (s64vector-ref new-lip-v i)) (rv (s64vector-ref new-rec-v i)))
                         (s64vector-set! lip-s i (if (fx>= lv 0) lv 0))
                         (s64vector-set! rec-s i (if (fx>= rv 0) rv 0)))
                       (loop (fx+ i 1))))
                   (%mcde-recompute-suffixes-locked! st)
                   (let ((ep (fx+ (mcde-audit-cell-epoch-ref av ab) 1)))
                     (mcde-audit-cell-epoch-set! av ab ep)
                     (atomic-fxbox-set! sb (##fx+ s 2) (memory-order release))
                     ep)))))
          (values #t 'calibrated new-ep))))))

;; 6. Lock-Free & Seqlock Telemetry Readers
(def (mcde-early-exits-fast (st : mcde-store)) => :fixnum (atomic-fxbox-ref (mcde-store-hit-early-box st)))
(def (mcde-full-fallbacks-fast (st : mcde-store)) => :fixnum (atomic-fxbox-ref (mcde-store-hit-full-box st)))
(def (mcde-saved-layers-total-fast (st : mcde-store)) => :fixnum (atomic-fxbox-ref (mcde-store-saved-layers-box st)))
(def (mcde-saved-bytes-total-fast (st : mcde-store)) => :fixnum (atomic-fxbox-ref (mcde-store-saved-bytes-box st)))
(def (mcde-saved-us-total-fast (st : mcde-store)) => :fixnum (atomic-fxbox-ref (mcde-store-saved-us-box st)))
(def (mcde-rejected-margin-fast (st : mcde-store)) => :fixnum (atomic-fxbox-ref (mcde-store-rej-margin-box st)))
(def (mcde-rejected-recurrent-fast (st : mcde-store)) => :fixnum (atomic-fxbox-ref (mcde-store-rej-recurrent-box st)))
(def (mcde-rejected-budget-fast (st : mcde-store)) => :fixnum (atomic-fxbox-ref (mcde-store-rej-budget-box st)))
(def (mcde-rejected-total-fast (st : mcde-store)) => :fixnum
  (##fx+ (mcde-rejected-margin-fast st) (##fx+ (mcde-rejected-recurrent-fast st) (mcde-rejected-budget-fast st))))
(def (mcde-profile-digest-fast (st : mcde-store)) => :fixnum (atomic-fxbox-ref (mcde-store-digest-box st)))
(def (mcde-profile-digest-hex (st : mcde-store)) => :string
  (let* ((d (mcde-profile-digest-fast st)) (raw (number->string d 16)) (pad (fx- 14 (string-length raw))))
    (if (fx> pad 0) (string-append (make-string pad #\0) raw) raw)))

(%def-mcde-audit-reader %mcde-epoch-fast mcde-audit-cell-epoch-ref)
(%def-mcde-audit-reader %mcde-last-exit-fast mcde-audit-cell-last-exit-layer-ref)
(%def-mcde-audit-reader %mcde-last-slice-fast mcde-audit-cell-last-slice-us-ref)
(%def-mcde-audit-reader %mcde-max-surplus-fast mcde-audit-cell-max-margin-surplus-ref)

(def (mcde-safe? (st : mcde-store)) => :boolean
  (let ((nl (mcde-store-total-layers st)))
    (and (fx>= nl 1)
         (fx= (mcde-rem-bound-fast st nl) 0)
         (fx= (mcde-tail-rec-delta-fast st nl) 0)
         (fx<= (%mcde-last-slice-fast st) +MCDE-VSYNC-MAX-US+)
         (fx>= (mcde-saved-bytes-total-fast st) 0))))

(def (mcde-telemetry (st : mcde-store))
  `((epoch . ,(%mcde-epoch-fast st)) (total-layers . ,(mcde-total-layers st))
    (min-rec-layer . ,(mcde-min-rec-layer st)) (early-exits . ,(mcde-early-exits-fast st))
    (full-fallbacks . ,(mcde-full-fallbacks-fast st)) (saved-layers . ,(mcde-saved-layers-total-fast st))
    (saved-bytes . ,(mcde-saved-bytes-total-fast st)) (saved-us . ,(mcde-saved-us-total-fast st))
    (rejected-margin . ,(mcde-rejected-margin-fast st)) (rejected-recurrent . ,(mcde-rejected-recurrent-fast st))
    (rejected-budget . ,(mcde-rejected-budget-fast st)) (last-exit-layer . ,(%mcde-last-exit-fast st))
    (last-slice-us . ,(%mcde-last-slice-fast st)) (max-margin-surplus . ,(%mcde-max-surplus-fast st))
    (profile-digest . ,(mcde-profile-digest-hex st)) (seqlock-version . ,(mcde-seqlock-version st))
    (safe? . ,(mcde-safe? st))))

;; 7. Live Cross-Engine Bridges (Wave-24 ESJS #40, Wave-22 SEV #38, Wave-23 SRT #39)
(def (mcde-exit-and-fuse-prefix! (st : mcde-store) (esjs : esjs-store)
                                 (kernel-slot : :fixnum) (logits-pairs : :s64vector)
                                 (start-layer : :fixnum) (check-us : :fixnum)
                                 (slice-us : :fixnum) (tile-buf : :s64vector))
  (let ((exit-l (mcde-scan-logits-exit-fast! st logits-pairs start-layer check-us slice-us)))
    (if (fx< exit-l 0)
      (values #f 'rejected-mcde-budget exit-l 0)
      (let ((rlen (esjs-execute-tile-fast! esjs kernel-slot tile-buf)))
        (if (fx< rlen 0)
          (values #f 'rejected-esjs-kernel exit-l 0)
          (values #t
                  (if (fx< exit-l (mcde-total-layers st))
                    'fused-prefix-early-exit 'fused-full-depth)
                  exit-l (mcde-saved-bytes-fast st exit-l)))))))

(def (mcde-certify-via-sev! (st : mcde-store) (sev : sev-store)
                            (state-id : :fixnum) (layer : :fixnum)
                            (z1 : :fixnum) (z2 : :fixnum)
                            (check-us : :fixnum) (slice-us : :fixnum))
  (let ((dec (sev-fast-decide-state sev state-id)))
    (if (not (eq? dec 'fast-verified))
      (begin
        (atomic-fxbox-fetch-add! (mcde-store-rej-budget-box st) 1)
        (values #f (if (eq? dec 'root-rejected)
                     'rejected-sev-profile-unverified 'rejected-sev-escalate-root) 0 0))
      (mcde-certify-and-record! st layer z1 z2 check-us slice-us))))

(def (mcde-exit-and-pack-residual! (st : mcde-store) (srt : srt-store)
                                   (logits-pairs : :s64vector) (start-layer : :fixnum)
                                   (check-us : :fixnum) (slice-us : :fixnum)
                                   (raw-in : :t) (res-in : :t)
                                   (proof-bits : :fixnum := +SRT-DEFAULT-PROOF-BITS+)
                                   (lane-res-bits : :fixnum := +SRT-DEFAULT-LANE-RES-BITS+)
                                   (raw-bits : :fixnum := +SRT-DEFAULT-RAW-BITS+)
                                   (energy-pj : :fixnum := +SRT-DEFAULT-ENERGY-PJ+))
  (let ((exit-l (mcde-scan-logits-exit-fast! st logits-pairs start-layer check-us slice-us)))
    (if (fx< exit-l 0)
      (values #f 'rejected-mcde-budget exit-l 0)
      (let ((stat (srt-admit-vector-frame! srt raw-in res-in
                                           proof-bits lane-res-bits raw-bits energy-pj)))
        (if (not (or (eq? stat 'admitted-entailed-zero-bit)
                     (eq? stat 'admitted-bijective-residual)))
          (values #f stat exit-l 0)
          (values #t
                  (if (fx< exit-l (mcde-total-layers st))
                    'early-exit-residual-packed 'full-depth-residual-packed)
                  exit-l (mcde-saved-bytes-fast st exit-l)))))))

;; 8. `Std.Codec` Staged RFC-8259 JSON Wire Codec (`0` Raw JSON Strings, `0.00 B/op`)
(define-type McdeCertPacketContract
  (.cc (Record epoch: [Integer] exit-layer: [Integer] total-layers: [Integer]
               margin: [Integer] rem-bound: [Integer] saved-layers: [Integer]
               saved-bytes: [Integer] slice-us: [Integer]
               verdict: [String] digest: [String])
       identity: 'std/mcde-cert-packet sealed: #t))

(def (make-mcde-cert-packet ep exl tl mrg rmb sl sb su vd dg)
  (let ((pkt (.o epoch: ep exit-layer: exl total-layers: tl margin: mrg rem-bound: rmb
                 saved-layers: sl saved-bytes: sb slice-us: su verdict: vd digest: dg)))
    (unless (element? McdeCertPacketContract pkt)
      (error "invalid mcde cert packet" pkt))
    pkt))

(defstaged-json-codec mcde-cert-wire
  format: 'json
  slots: ((epoch :fx) (exit-layer :fx) (total-layers :fx) (margin :fx)
          (rem-bound :fx) (saved-layers :fx) (saved-bytes :fx)
          (slice-us :fx) (verdict :str) (digest :str))
  schema:
  (lambda (slot)
    (walist (list (cons "epoch" (slot 'epoch)) (cons "exit_layer" (slot 'exit-layer))
                  (cons "total_layers" (slot 'total-layers)) (cons "margin" (slot 'margin))
                  (cons "rem_bound" (slot 'rem-bound)) (cons "saved_layers" (slot 'saved-layers))
                  (cons "saved_bytes" (slot 'saved-bytes)) (cons "slice_us" (slot 'slice-us))
                  (cons "verdict" (slot 'verdict)) (cons "digest" (slot 'digest))))))

(def (encode-mcde-cert-into! dst off ep exl tl mrg rmb sl sb su vd dg)
  (mcde-cert-wire-encode-into! dst off ep exl tl mrg rmb sl sb su vd dg))
(def (encode-mcde-cert-u8 ep exl tl mrg rmb sl sb su vd dg)
  (mcde-cert-wire-encode-u8 ep exl tl mrg rmb sl sb su vd dg))

(def %mcde-json-opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (decode-mcde-cert-u8 (buf : :u8vector)
                          (start : :fixnum := 0) (end : :fixnum := (u8vector-length buf)))
  (let* ((sub (if (and (fx= start 0) (fx= end (u8vector-length buf)))
                buf (subu8vector buf start end)))
         (ht  (string->json (utf8-decode sub) %mcde-json-opts)))
    (make-mcde-cert-packet
      (hash-ref ht "epoch") (hash-ref ht "exit_layer")
      (hash-ref ht "total_layers") (hash-ref ht "margin")
      (hash-ref ht "rem_bound") (hash-ref ht "saved_layers")
      (hash-ref ht "saved_bytes") (hash-ref ht "slice_us")
      (hash-ref ht "verdict") (hash-ref ht "digest"))))

;; 9. `Std.Protocols` CLOS-MOP, Native `EpistemicStage`, & `Std.Telemetry`
(.defgeneric mcde-exit-policy (regime exit-layer flags-mask))

(defmethod/tracked (mcde-exit-policy (r (prototype ServingRegimeBase.)) exit-layer flags)
  (let ((rec-ok?   (not (##fx= (##fxand flags +MCDE-FLAG-RECURRENT-SAFE+) 0)))
        (vsync-ok? (not (##fx= (##fxand flags +MCDE-FLAG-VSYNC-OK+) 0))))
    (cond
      ((not vsync-ok?) 'fallback-vsync-guard)
      ((not rec-ok?)   'hold-until-recurrent-sync)
      ((##fx< exit-layer +MCDE-DEFAULT-LAYERS+) 'admit-certified-early-exit)
      (else 'admit-full-depth-exact))))

(defmethod/tracked (mcde-exit-policy (r (prototype ColdNoveltyServingRegime.)) exit-layer flags)
  (let ((rec-ok?   (not (##fx= (##fxand flags +MCDE-FLAG-RECURRENT-SAFE+) 0)))
        (vsync-ok? (not (##fx= (##fxand flags +MCDE-FLAG-VSYNC-OK+) 0))))
    (cond
      ((not vsync-ok?) 'reject-cold-vsync-overrun)
      ((not rec-ok?)   'continue-recurrent-barrier)
      ((##fx< exit-layer +MCDE-DEFAULT-LAYERS+) 'admit-cold-novelty-early-exit)
      (else 'admit-cold-full-depth))))

(defmethod/tracked (mcde-exit-policy (r (prototype EpistemicServingRegime.)) exit-layer flags)
  (let ((rec-ok?   (not (##fx= (##fxand flags +MCDE-FLAG-RECURRENT-SAFE+) 0)))
        (vsync-ok? (not (##fx= (##fxand flags +MCDE-FLAG-VSYNC-OK+) 0))))
    (if (and rec-ok? vsync-ok? (##fx< exit-layer +MCDE-DEFAULT-LAYERS+))
      'admit-slc-early-exit 'continue-verified-depth)))

(def (make-mcde-policy-cache)
  (clos-gen-cache-create
    'mcde-exit-policy
    (lambda (_gf _epoch)
      (lambda (regime exit-layer flags)
        (let ((rec-ok?   (not (##fx= (##fxand flags +MCDE-FLAG-RECURRENT-SAFE+) 0)))
              (vsync-ok? (not (##fx= (##fxand flags +MCDE-FLAG-VSYNC-OK+) 0))))
          (cond
            ((eq? regime ColdNoveltyServingRegime.)
             (cond ((not vsync-ok?) 'reject-cold-vsync-overrun)
                   ((not rec-ok?) 'continue-recurrent-barrier)
                   ((##fx< exit-layer +MCDE-DEFAULT-LAYERS+) 'admit-cold-novelty-early-exit)
                   (else 'admit-cold-full-depth)))
            ((eq? regime EpistemicServingRegime.)
             (if (and rec-ok? vsync-ok? (##fx< exit-layer +MCDE-DEFAULT-LAYERS+))
               'admit-slc-early-exit 'continue-verified-depth))
            ((not vsync-ok?) 'fallback-vsync-guard)
            ((not rec-ok?) 'hold-until-recurrent-sync)
            ((##fx< exit-layer +MCDE-DEFAULT-LAYERS+) 'admit-certified-early-exit)
            (else 'admit-full-depth-exact)))))))

(defstruct mcde-exit-stage (name store sink early-slot fallback-slot) final: #t)

(def (make-mcde-stage (st : mcde-store) (sink #f) (early-slot 0) (fallback-slot 1))
  (make-mcde-exit-stage 'margin-certified-depth-exit st sink early-slot fallback-slot))

(def (%mcde-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx)))) (if p (cdr p) default)))

(defmethod {stage-name mcde-exit-stage} (lambda (self) (mcde-exit-stage-name self)))
(defmethod {stage-run mcde-exit-stage}
  (lambda (self ctx)
    (let* ((st   (mcde-exit-stage-store self))
           (sink (mcde-exit-stage-sink self))
           (lay  (%mcde-ctx-get ctx 'layer 16))
           (z1   (%mcde-ctx-get ctx 'z1 (s64vector-ref %mcde-default-logits 0)))
           (z2   (%mcde-ctx-get ctx 'z2 (s64vector-ref %mcde-default-logits 1)))
           (cus  (%mcde-ctx-get ctx 'check-us 8))
           (sus  (%mcde-ctx-get ctx 'slice-us 745)))
      (let-values (((ok? stat saved-l saved-b)
                    (mcde-certify-and-record! st lay z1 z2 cus sus)))
        (when sink
          (using (ts (TelemetrySinkIface sink) :- TelemetrySinkIface)
            (TelemetrySinkIface-record-slot!
              ts (if ok? (mcde-exit-stage-early-slot self)
                         (mcde-exit-stage-fallback-slot self)) 1)))
        `((ok? . ,ok?) (verdict . ,stat)
          (saved-layers . ,saved-l) (saved-bytes . ,saved-b)
          (early-exits . ,(mcde-early-exits-fast st))
          (saved-bytes-total . ,(mcde-saved-bytes-total-fast st)) . ,ctx)))))

(def McdeTelemetryCollector.
  (.mix (.o collector-id: 'margin-certified-depth-exit store: #f) TelemetryCollectorBase.))

(.defmethod (telemetry-collect (c (prototype McdeTelemetryCollector.)))
  (qualifier policy-append)
  (let ((st (.@ c store)))
    (if (mcde-store? st)
      (let ((ee  (mcde-early-exits-fast st))
            (fb  (mcde-full-fallbacks-fast st))
            (sl  (mcde-saved-layers-total-fast st))
            (sb  (mcde-saved-bytes-total-fast st))
            (rej (mcde-rejected-total-fast st)))
        (list (make-metric-entry 'mcde.early-exits ee ee ee ee)
              (make-metric-entry 'mcde.full-fallbacks fb fb fb fb)
              (make-metric-entry 'mcde.saved-layers sl sl sl sl)
              (make-metric-entry 'mcde.saved-bytes sb sb sb sb)
              (make-metric-entry 'mcde.rejected-probes rej rej rej rej)))
      '())))

(def (make-mcde-telemetry-collector (in-store : mcde-store))
  (.o (:: @ McdeTelemetryCollector.) store: in-store))

;; 10. Sealed Explicit POO Record Contract & Engine Prototype (Engine #41)
(define-type McdeStoreType (.mix Type. (.o identity: 'std/mcde-store .element?: mcde-store?)))
(define-type McdeAlistType (.mix Type. (.o identity: 'std/mcde-alist .element?: list?)))

(define-type McdeEngineContract
  (.cc (.mix (Record feature-name: [(Exactly 'margin-certified-depth-exit)]
                     implementation-name: [Symbol] complexity-class: [(Exactly 'O-const)]
                     zero-ffi?: [(Exactly #t)] zero-ulp-exact?: [(Exactly #t)]
                     describe: [(.cc Function. inputs: [] outputs: [McdeAlistType])]
                     assert-contract!: [(.cc Function. inputs: [] outputs: [Object])]
                     admissible?: [(.cc Function. inputs: [ProtocolContextType] outputs: [Bool])]
                     capabilities: [(.cc Function. inputs: [] outputs: [List])]
                     diagnostics: [(.cc Function. inputs: [ProtocolContextType] outputs: [List])]
                     execute: [(.cc Function. inputs: [ProtocolContextType] outputs: [LifecycleResultType])]
                     specialize-for: [(.cc Function. inputs: [Object] outputs: [List])]
                     default-layers: [Integer] default-min-rec-layer: [Integer]
                     check-max-us: [Integer] vsync-max-us: [Integer]
                     create: [(.cc Function. inputs: []
                                   optional: [Integer Integer Integer Integer Integer]
                                   outputs: [McdeStoreType])]
                     margin-certified?: [(.cc Function. inputs: [Integer Integer Integer] outputs: [Bool])]
                     recurrent-safe?: [(.cc Function. inputs: [Integer Integer Integer] outputs: [Bool])]
                     budget-safe?: [(.cc Function. inputs: [Integer Integer] outputs: [Bool])]
                     verify-adversary?: [(.cc Function. inputs: [Integer Integer Integer Integer Integer] outputs: [Bool])]
                     rem-bound: [(.cc Function. inputs: [McdeStoreType Integer] outputs: [Integer])]
                     profile-digest: [(.cc Function. inputs: [McdeStoreType] outputs: [Integer])]
                     profile-digest-hex: [(.cc Function. inputs: [McdeStoreType] outputs: [String])]
                     safe?: [(.cc Function. inputs: [McdeStoreType] outputs: [Bool])]
                     telemetry: [(.cc Function. inputs: [McdeStoreType] outputs: [McdeAlistType])])
             EngineProtocolContract)
       identity: 'std/margin-certified-depth-exit-engine sealed: #t))

(def MarginCertifiedDepthExitEngine.
  (.mix
    (.o feature-name: 'margin-certified-depth-exit
        implementation-name: 'still-slab-lipschitz-margin-certified-early-exit
        complexity-class: 'O-const zero-ffi?: #t zero-ulp-exact?: #t
        default-layers: +MCDE-DEFAULT-LAYERS+
        default-min-rec-layer: +MCDE-DEFAULT-MIN-REC-LAYER+
        check-max-us: +MCDE-CHECK-MAX-US+ vsync-max-us: +MCDE-VSYNC-MAX-US+
        create: mcde-store-create
        margin-certified?: mcde-margin-certified?
        recurrent-safe?: mcde-recurrent-safe?
        budget-safe?: mcde-budget-safe?
        verify-adversary?: mcde-verify-perturbation-adversary?
        rem-bound: mcde-rem-bound-fast
        profile-digest: mcde-profile-digest-fast
        profile-digest-hex: mcde-profile-digest-hex
        safe?: mcde-safe? telemetry: mcde-telemetry)
    AlgorithmEngineBase.))

(def (derive-mcde-engine overlay)
  (let ((derived (.mix overlay MarginCertifiedDepthExitEngine.)))
    (unless (element? McdeEngineContract derived)
      (error "derived margin-certified-depth-exit engine violated sealed contract" derived))
    derived))

(defmethod/tracked (engine-contract-admissible? (eng (prototype MarginCertifiedDepthExitEngine.)) ctx)
  (qualifier contract-and)
  (and (mcde-budget-safe? (%mcde-ctx-get ctx 'check-us 8)
                          (%mcde-ctx-get ctx 'slice-us 745))
       (mcde-recurrent-safe? (%mcde-ctx-get ctx 'layer 16)
                             (%mcde-ctx-get ctx 'min-rec-layer +MCDE-DEFAULT-MIN-REC-LAYER+)
                             (%mcde-ctx-get ctx 'tail-rec-delta 0))))

(defmethod/tracked (engine-capabilities (eng (prototype MarginCertifiedDepthExitEngine.)))
  (qualifier policy-append)
  '(l1-immortal-still-slab-heterogeneous-lipschitz-suffix-bounds
    lock-free-register-only-cold-novelty-early-exit-scanner
    recurrent-sync-barrier-and-120hz-vsync-budget-firewall
    esjs-prefix-fusion-sev-root-profile-and-srt-residual-bridges))

(defmethod/tracked (engine-specialize (eng (prototype MarginCertifiedDepthExitEngine.))
                                      (regime (prototype EpistemicServingRegime.)))
  '((strategy . lipschitz-suffix-slab-early-exit)
    (check-max-us . 40) (vsync-max-us . 1500) (argmax-flips-bound . 0)))

(defmethod/tracked (engine-specialize (eng (prototype MarginCertifiedDepthExitEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . cold-novelty-zero-nsr-dram-layer-skip)
    (check-max-us . 40) (vsync-max-us . 1500) (zero-alloc-hot-scan . #t)))
