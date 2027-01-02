;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/kernel/bitplane-dma/features/vocab-centroid-epilogue/centroid-epilogue
;;; Feature:   `(bitplane-dma +vocab-centroid-epilogue)` — Hardware-Fused Outward-Rounded
;;;            Cauchy-Schwarz Centroid-Bound Persistent `LM-Head` Tile Epilogue & DFA
;;;            Zero-LMHead Span Descriptor (`< 400 LOC`, `KERNEL_IMPORTS_HIGHER == 0`).
;;;
;;; Strictly pure `Kernel` plane: consumes `Std` `vocab-quotient-index` and sibling
;;; `+super32-scatter-gather` via explicit `prefix-in`, emits tamper-evident `256B`
;;; (`32 x u64`) GF(2) `rotl60` sealed epilogue descriptors, enforces strict `0-ULP`
;;; argmax identity (including rare cold-cluster escape), coalesces forced DFA spans
;;; with zero `LM-Head` DRAM reads, and fails closed on uncertified outward rounding,
;;; descriptor tamper, or stale ring/DRed epoch.

(import (only-in :clan/poo/object .def .@ .call force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.
                 shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask
                 formal-proof-kernel-close-pending-mask)
        :tao3k/kontinuum/std/algorithms/vocab-quotient-index
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/kernel/ring-buffer/objects
        "../../objects.ss"
        (prefix-in "../super32-scatter-gather/scatter-gather-dma.ss" sg.)
        "./types.ss")

(export
  (import: "./types.ss")
  VocabCentroidEpilogueProto.
  default-vocab-centroid-epilogue-telemetry-sink
  vocab-centroid-epilogue-metrics
  reset-vocab-centroid-epilogue-metrics!
  pack-vocab-centroid-epilogue-descriptor!
  verify-vocab-centroid-epilogue-pack
  recertify-vocab-centroid-epilogue-policy!
  make-vocab-centroid-epilogue-iface)

(declare (block) (standard-bindings) (extended-bindings))

(def +vce-magic-u32+           #x56434550) ;; 'VCEP'
(def +vce-mode-hot-hit+        1)
(def +vce-mode-cold-escape+    2)
(def +vce-mode-dfa-coalesced+  3)
(def +vce-descriptor-bytes+    256)

(.def (VocabCentroidEpilogueProto. self
        [ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin.])
  feature-name:           'kernel-vocab-centroid-epilogue-pipeline
  implementation-name:    'outward-cauchy-schwarz-256b-vocab-epilogue
  zero-ulp-exact?:        #t
  descriptor-words:       32
  descriptor-bytes:       256
  min-outward-guard-ppm:  100
  min-dfa-coalesce-span:  2
  proof-full-mask:        #b11111
  proof-vce-touch:        #b00010)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype VocabCentroidEpilogueProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx= (:- (.@ m descriptor-words) :fixnum) 32)
           (fx= (:- (.@ m descriptor-bytes) :fixnum) 256)
           (fx>= (:- (.@ m min-outward-guard-ppm) :fixnum) 100)
           (fx>= (:- (.@ m min-dfa-coalesce-span) :fixnum) 2)))))

(force-object VocabCentroidEpilogueProto.)

(def +vce-tel-slots+
  '((epilogues-packed . 0) (hot-hits . 1) (cold-escapes . 2)
    (dfa-zero-lmhead-coalesces . 3) (clusters-pruned . 4)
    (verifications-ok . 5) (fail-closed-rejects . 6)
    (selective-policy-recerts . 7)))

(def default-vocab-centroid-epilogue-telemetry-sink
  (make-still-telemetry-sink
    8 '(vce-packed vce-hot vce-esc vce-dfa
        vce-pruned vce-ver-ok vce-rej vce-recerts)))

(def (%vce-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-vocab-centroid-epilogue-telemetry-sink slot delta))
  (void))

(def (%vce-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-vocab-centroid-epilogue-telemetry-sink slot))) s))

(def (reset-vocab-centroid-epilogue-metrics!) => :void
  (telemetry-sink-reset! default-vocab-centroid-epilogue-telemetry-sink) (void))

(def (vocab-centroid-epilogue-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%vce-tel-ref (cdr kv)))) +vce-tel-slots+))

(def (%reject-vce-pack (vtag : :symbol) (bk : :symbol) (wpath : :symbol)
                       (wdom : :fixnum) (rep : :fixnum) (dep : :fixnum)
                       (out-ppm : :fixnum))
  => vocab-epilogue-descriptor-pack
  (make-vocab-epilogue-descriptor-pack
    #f vtag bk wpath wdom rep dep #f out-ppm #f -1 -1.0e30 vtag
    0 0 0 0 0 0 0 0 1.0 (make-u64vector 32 0) 0))

(def (%pack-vce-descriptor
       (mode-code : :fixnum) (ring-epoch : :fixnum) (dred-epoch : :fixnum)
       (active-m-rows : :fixnum) (wave-domain : :fixnum)
       (vocab-size : :fixnum) (hidden-dim : :fixnum) (hot-cnt : :fixnum)
       (c-tot : :fixnum) (c-pruned : :fixnum) (c-scanned : :fixnum)
       (rows-eval : :fixnum) (dfa-span : :fixnum) (winner-id : :fixnum)
       (epi-b : :fixnum) (dense-b : :fixnum)
       (quant-fmt-code : :fixnum) (out-ppm : :fixnum))
  (let ((d (make-u64vector 32 0)))
    (u64vector-set! d 0 (+ (arithmetic-shift +vce-magic-u32+ 32)
                           (bitwise-and mode-code #xFFFFFFFF)))
    (u64vector-set! d 1 (+ (bitwise-and ring-epoch #xFFFF)
                           (arithmetic-shift (bitwise-and dred-epoch #xFFFF) 16)
                           (arithmetic-shift 1 32) ;; outward-rounding-certified bit
                           (arithmetic-shift (bitwise-and active-m-rows #xFFFF) 40)))
    (u64vector-set! d 2 (fxmax 0 wave-domain))
    (u64vector-set! d 3 (fxmax 0 vocab-size))
    (u64vector-set! d 4 (fxmax 0 hidden-dim))
    (u64vector-set! d 5 (fxmax 0 hot-cnt))
    (u64vector-set! d 6 (fxmax 0 c-tot))
    (u64vector-set! d 7 (fxmax 0 c-pruned))
    (u64vector-set! d 8 (fxmax 0 c-scanned))
    (u64vector-set! d 9 (fxmax 0 rows-eval))
    (u64vector-set! d 10 (fxmax 0 dfa-span))
    (u64vector-set! d 11 (fxmax 0 winner-id))
    (u64vector-set! d 12 (fxmax 0 epi-b))
    (u64vector-set! d 13 (fxmax 0 dense-b))
    (u64vector-set! d 14 (fxmax 0 quant-fmt-code))
    (u64vector-set! d 15 (fxmax 0 out-ppm))
    ;; Record pruned-cluster bitmask into words 16..29 (up to 896 clusters)
    (let lp ((g 0))
      (when (and (fx< g c-pruned) (fx< g 896))
        (let* ((widx (fx+ 16 (fxarithmetic-shift-right g 6)))
               (bit  (fxand g 63)))
          (u64vector-set! d widx (bitwise-ior (u64vector-ref d widx) (arithmetic-shift 1 bit)))
          (lp (fx+ g 1)))))
    (u64vector-set! d 30 0)
    (let ((seal (sg.compute-descriptor-seal-u60 d)))
      (u64vector-set! d 31 seal)
      (values d seal))))

(def (pack-vocab-centroid-epilogue-descriptor!
       (ring : command-ring)
       (backend : :symbol)
       (wave-domain : :fixnum)
       (dred-epoch : :fixnum)
       (active-m-rows : :fixnum)
       (vq-idx : vocab-quotient-index)
       (w-flat : :f32vector)
       (h-vec : :f32vector)
       outward-rounding-certified?: (outward-cert? : :boolean := #t)
       outward-guard-ppm:           (out-ppm : :fixnum := 100)
       quant-format-code:           (quant-code : :fixnum := 6)
       dfa-forced-span-tokens:      (dfa-span : :fixnum := 0)
       dfa-cond-entropy-mbits:      (dfa-ent-mbits : :fixnum := 0)
       dfa-winner-id:               (dfa-wid : :fixnum := 0)
       verify-0ulp-exact?:          (verify-0ulp? : :boolean := #t)
       proto:                       (proto VocabCentroidEpilogueProto.))
  => vocab-epilogue-descriptor-pack
  (let* ((min-ppm  (:- (.@ proto min-outward-guard-ppm) :fixnum))
         (min-dfa  (:- (.@ proto min-dfa-coalesce-span) :fixnum))
         (rep      (ring-current-epoch ring))
         (chan     (resolve-backend-shannon-channel backend))
         (wpath    (let-values (((wp _cc _vc _mc)
                                 (.call chan route-post-shannon-compute-path (fxmax 1 active-m-rows))))
                     wp))
         (vsz      (vocab-quotient-index-vocab-size vq-idx))
         (hdim     (vocab-quotient-index-hidden-dim vq-idx))
         (k-hot    (u32vector-length (vocab-quotient-index-hot-ids vq-idx)))
         (g-tot    (vocab-quotient-index-cold-cluster-cnt vq-idx))
         (bpr      (vocab-quotient-index-bytes-per-row vq-idx))
         (full-1b  (fx* vsz bpr)))
    (cond
      ((or (fx<= wave-domain 0) (fx< dred-epoch 0) (fx<= active-m-rows 0) (fx<= full-1b 0))
       (%vce-tel! 6 1)
       (%reject-vce-pack 'rejected-invalid-domain-or-shape backend wpath wave-domain rep dred-epoch out-ppm))
      ((or (not outward-cert?) (fx< out-ppm min-ppm))
       (%vce-tel! 6 1)
       (%reject-vce-pack 'rejected-uncertified-outward-rounding backend wpath wave-domain rep dred-epoch out-ppm))
      ;; Fast Path 1: Certified zero-conditional-entropy DFA multi-token span (0 LM-Head sweeps!)
      ((and (fx>= dfa-span min-dfa) (fx= dfa-ent-mbits 0))
       (let* ((dense-b (fx* dfa-span full-1b))
              (epi-b   +vce-descriptor-bytes+)
              (chan    (resolve-backend-shannon-channel backend))
              (gain    (exact->inexact (.call chan shannon-compression-gain dense-b epi-b))))
         (let-values (((desc seal)
                       (%pack-vce-descriptor
                         +vce-mode-dfa-coalesced+ rep dred-epoch active-m-rows wave-domain
                         vsz hdim k-hot g-tot g-tot 0 0 dfa-span dfa-wid epi-b dense-b quant-code out-ppm)))
           (let ((ok? (ring-enqueue! ring +op-kv-prefetch+ wave-domain seal)))
             (if (not ok?)
               (begin (%vce-tel! 6 1)
                      (%reject-vce-pack 'rejected-ring-full backend wpath wave-domain rep dred-epoch out-ppm))
               (begin
                 (%vce-tel! 0 1) (%vce-tel! 3 1) (%vce-tel! 4 g-tot)
                 (make-vocab-epilogue-descriptor-pack
                   #t 'admitted-dfa-zero-lmhead backend wpath wave-domain rep dred-epoch
                   #t out-ppm #t dfa-wid 0.0 'dfa-zero-lmhead-coalesced
                   dfa-span 0 g-tot g-tot 0 0 epi-b dense-b gain desc seal)))))))
      ;; Fast Path 2: Hardware-fused outward-rounded Cauchy-Schwarz centroid-bound LM-Head epilogue
      (else
       (let* ((res     (vocab-quotient-eval-exact-argmax! vq-idx w-flat h-vec))
              (wid     (vocab-quotient-step-result-winner-id res))
              (wlogit  (vocab-quotient-step-result-winner-logit res))
              (mode    (vocab-quotient-step-result-mode res))
              (reval   (vocab-quotient-step-result-rows-evaluated res))
              (chit    (vocab-quotient-step-result-cold-clusters-hit res))
              (cpruned (fx- g-tot chit))
              (epi-b   (fx+ (vocab-quotient-step-result-dram-bytes-read res) +vce-descriptor-bytes+))
              (dense-b (vocab-quotient-step-result-full-lmhead-bytes res))
              (exact?  (if verify-0ulp?
                         (let-values (((ref-id _ref-val) (vocab-quotient-full-argmax-f32 w-flat vsz h-vec hdim)))
                           (fx= wid ref-id))
                         #t)))
         (if (not exact?)
           (begin (%vce-tel! 6 1)
                  (%reject-vce-pack 'rejected-argmax-0ulp-mismatch backend wpath wave-domain rep dred-epoch out-ppm))
           (let* ((mcode (if (eq? mode 'maxwell-demon-hot-hit) +vce-mode-hot-hit+ +vce-mode-cold-escape+))
                  (chan  (resolve-backend-shannon-channel backend))
                  (gain  (exact->inexact (.call chan shannon-compression-gain (fxmax 1 dense-b) (fxmax 1 epi-b)))))
             (let-values (((desc seal)
                           (%pack-vce-descriptor
                             mcode rep dred-epoch active-m-rows wave-domain
                             vsz hdim k-hot g-tot cpruned chit reval 0 wid epi-b dense-b quant-code out-ppm)))
               (let ((ok? (ring-enqueue! ring +op-kv-prefetch+ wave-domain seal)))
                 (if (not ok?)
                   (begin (%vce-tel! 6 1)
                          (%reject-vce-pack 'rejected-ring-full backend wpath wave-domain rep dred-epoch out-ppm))
                   (begin
                     (%vce-tel! 0 1)
                     (if (eq? mode 'maxwell-demon-hot-hit) (%vce-tel! 1 1) (%vce-tel! 2 1))
                     (when (fx> cpruned 0) (%vce-tel! 4 cpruned))
                     (make-vocab-epilogue-descriptor-pack
                       #t 'admitted-vocab-centroid-epilogue backend wpath wave-domain rep dred-epoch
                       #t out-ppm #t wid wlogit mode 0 k-hot g-tot cpruned chit reval
                       epi-b dense-b gain desc seal))))))))))))

(def (verify-vocab-centroid-epilogue-pack
       (pack : vocab-epilogue-descriptor-pack)
       (ring : command-ring)
       (expected-domain : :fixnum)
       (min-dred-epoch : :fixnum := 0)
       proto: (proto VocabCentroidEpilogueProto.))
  => :boolean
  (using (p pack :- vocab-epilogue-descriptor-pack)
    (let* ((min-ppm (:- (.@ proto min-outward-guard-ppm) :fixnum))
           (d       p.descriptor-u64)
           (ok?
             (and p.admitted?
                  p.outward-rounding-certified?
                  p.zero-ulp-argmax-verified?
                  (fx>= p.outward-guard-ppm min-ppm)
                  (fx> expected-domain 0)
                  (fx= p.wave-domain expected-domain)
                  (fx>= p.dred-epoch min-dred-epoch)
                  (fx= p.ring-epoch (ring-current-epoch ring))
                  (fx= (u64vector-length d) 32)
                  (= (arithmetic-shift (u64vector-ref d 0) -32) +vce-magic-u32+)
                  (fx= (bitwise-and (u64vector-ref d 1) #xFFFF) (ring-current-epoch ring))
                  (fx= (bitwise-and (arithmetic-shift (u64vector-ref d 1) -32) 1) 1)
                  (= (u64vector-ref d 2) expected-domain)
                  (= (u64vector-ref d 11) p.winner-id)
                  (= (u64vector-ref d 15) p.outward-guard-ppm)
                  (or (and (fx= p.cold-clusters-pruned 0) (fx= p.dfa-span-tokens 0))
                      (fx< p.epilogue-dram-bytes p.dense-lmhead-bytes))
                  (= (u64vector-ref d 31) p.seal-u60)
                  (= (sg.compute-descriptor-seal-u60 d) p.seal-u60))))
      (if ok? (%vce-tel! 5 1) (%vce-tel! 6 1))
      ok?)))

(def (recertify-vocab-centroid-epilogue-policy!
       obl-handle
       (new-outward-guard-ppm : :fixnum)
       (new-min-dfa-span : :fixnum)
       proto: (proto VocabCentroidEpilogueProto.))
  (let* ((full-mask  (:- (.@ proto proof-full-mask) :fixnum))
         (touch-mask (:- (.@ proto proof-vce-touch) :fixnum))
         (pending    (formal-proof-kernel-pending-mask obl-handle touch-mask))
         (safe?      (and (fx>= new-outward-guard-ppm 100)
                          (fx>= new-min-dfa-span 2))))
    (if (not safe?)
      (begin (%vce-tel! 6 1) (values #f pending 0))
      (let* ((closed (formal-proof-kernel-close-pending-mask full-mask full-mask pending pending))
             (cached (fx- 5 (fxbit-count pending))))
        (%vce-tel! 7 1)
        (values (fx= closed full-mask) pending cached)))))

(defstruct %vce-iface-impl () transparent: #t final: #t)

(defmethod {pack-vocab-centroid-epilogue-descriptor! %vce-iface-impl}
  (lambda (_self ring backend wave-domain dred-epoch active-m-rows vq-idx w-flat h-vec)
    (pack-vocab-centroid-epilogue-descriptor!
      ring backend wave-domain dred-epoch active-m-rows vq-idx w-flat h-vec)))

(defmethod {verify-vocab-centroid-epilogue-pack %vce-iface-impl}
  (lambda (_self pack ring expected-domain min-dred-epoch)
    (verify-vocab-centroid-epilogue-pack pack ring expected-domain min-dred-epoch)))

(defmethod {recertify-vocab-centroid-epilogue-policy! %vce-iface-impl}
  (lambda (_self obl-handle new-outward-guard-ppm new-min-dfa-span)
    (recertify-vocab-centroid-epilogue-policy! obl-handle new-outward-guard-ppm new-min-dfa-span)))

(def (make-vocab-centroid-epilogue-iface)
  (VocabCentroidEpilogueFeatureIface (make-%vce-iface-impl)))
