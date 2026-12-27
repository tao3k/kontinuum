;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Physical Elastic Multi-Precision MoE Weight Slab Store (low-bit `Q2_0_EMMU`
;;; + EoRA low-rank residual codec), Zero-Allocation Fused Matvec, and Bounded
;;; Static Direct-Ring Cold Streaming. Pure Gerbil Scheme + POO/MOP, zero C/FFI,
;;; strongly typed.

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.
                 shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy
                 ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/host-device-port-capability
                 host-block-device-open host-block-device-seek
                 host-block-device-read host-block-device-write host-block-device-close!)
        (only-in :tao3k/kontinuum/std/algorithms/stratified-quant f32->f16-rn f16->f32)
        (only-in :tao3k/kontinuum/std/ops/hash-ops
                 +fnv64-offset+ +u64-mask+ fnv64-mix-int-le)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-put-u16-le! u8-ref-u16-le u8-put-f32-le! u8-ref-f32-le)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops dot-f32)
        :tao3k/kontinuum/std/telemetry/objects
        "intent-moe-residency.ss"
        "uma-coexistent-moe-governor.ss")

(export
  PhysicalElasticMoeSlabProto.
  +elastic-slab-block-weights+ +elastic-slab-f32-block-bytes+
  +elastic-slab-q4-block-bytes+ +elastic-slab-q2-block-bytes+
  (struct-out q2-eora-matrix)
  (struct-out physical-expert-slab)
  (struct-out physical-elastic-moe-store)
  default-physical-elastic-slab-telemetry-sink
  physical-elastic-slab-metrics reset-physical-elastic-slab-metrics!
  elastic-slab-q2-bytes elastic-slab-q4-equiv-bytes elastic-slab-eora-factor-bytes
  elastic-slab-eora-rank-admissible? elastic-slab-select-exec-path
  elastic-slab-matrix-live-bytes elastic-slab-q2-u8-seal
  pack-matrix-q2-0-emmu verify-q2-eora-matrix-seal?
  fit-eora-residual! drop-eora-factors! dequant-q2-eora-matrix-f32 q2-eora-matvec-f32!
  create-physical-elastic-moe-store physical-elastic-moe-store-close!
  physical-elastic-moe-bind-model-weights!
  physical-elastic-moe-slab-ref physical-elastic-moe-slab-live-bytes
  physical-elastic-moe-store-live-bytes physical-elastic-moe-transition-slot!
  physical-elastic-moe-exec-expert! physical-elastic-moe-store-stats)

(declare (block) (standard-bindings) (extended-bindings))

(def +elastic-slab-block-weights+   32)
(def +elastic-slab-f32-block-bytes+ 128)
(def +elastic-slab-q4-block-bytes+  18)
(def +elastic-slab-q2-block-bytes+  10)

;; ── Open POO Extension Contract over `Std.Contracts` Shannon First Law ───────

(.def (PhysicalElasticMoeSlabProto. self
       [OsCoexistentElasticMoeProto. ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin.])
  feature-name:           'edvm-physical-elastic-moe-slab
  implementation-name:    'physical-elastic-lowbit-eora-direct-ring-moe-slab
  zero-ulp-exact?:        #t
  default-eora-rank:      2
  default-power-iters:    3
  default-ring-cap-bytes: 16777216)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype PhysicalElasticMoeSlabProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx>= (:- (.@ m default-eora-rank) :fixnum) 0)
           (fx>= (:- (.@ m default-power-iters) :fixnum) 1)
           (fx> (:- (.@ m default-ring-cap-bytes) :fixnum) 0)))
    (.defmethod (engine-capabilities (m (prototype PhysicalElasticMoeSlabProto.)))
      (qualifier (policy-append))
      '(physical-q2-0-emmu-weight-compression
        deterministic-pythagorean-eora-residual
        zero-alloc-fused-q2-eora-matvec
        host-block-device-bounded-direct-ring))))

(force-object PhysicalElasticMoeSlabProto.)

;; ── Lock-Free 128B `still` Telemetry Sink ────────────────────────────────────

(def +elastic-slab-tel-slots+
  '((q2-packs . 0) (eora-fits . 1) (fused-q2-eora-execs . 2) (fused-q2-warm-execs . 3)
    (exact-fp32-execs . 4) (cold-direct-reads . 5) (seal-rejects . 6) (physical-bytes-freed-kb . 7)))

(def default-physical-elastic-slab-telemetry-sink
  (make-still-telemetry-sink
    8
    '(elastic-slab-q2-packs elastic-slab-eora-fits elastic-slab-fused-q2-eora-execs
      elastic-slab-fused-q2-warm-execs elastic-slab-exact-fp32-execs
      elastic-slab-cold-direct-reads elastic-slab-seal-rejects
      elastic-slab-physical-bytes-freed-kb)))

(def (%elastic-slab-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (fx> delta 0) (telemetry-sink-record-slot! default-physical-elastic-slab-telemetry-sink slot delta))
  (void))

(def (%elastic-slab-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-physical-elastic-slab-telemetry-sink slot))) s))

(def (physical-elastic-slab-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%elastic-slab-tel-ref (cdr kv)))) +elastic-slab-tel-slots+))

(def (reset-physical-elastic-slab-metrics!) => :void
  (telemetry-sink-reset! default-physical-elastic-slab-telemetry-sink) (void))

;; ── Formally Verified Guards (Bit-Exact with Lean 4) ─────────────────────────

(def (elastic-slab-q2-bytes (n-blocks : :fixnum)) => :fixnum
  (fx* (fxmax 0 n-blocks) +elastic-slab-q2-block-bytes+))

(def (elastic-slab-q4-equiv-bytes (n-blocks : :fixnum)) => :fixnum
  (fx* (fxmax 0 n-blocks) +elastic-slab-q4-block-bytes+))

(def (elastic-slab-eora-factor-bytes (rows : :fixnum) (cols : :fixnum)
                                     (rank : :fixnum) (elem-bytes : :fixnum := 4)) => :fixnum
  (fx* (fxmax 0 rank) (fx* (fx+ (fxmax 0 rows) (fxmax 0 cols)) (fxmax 0 elem-bytes))))

(def (elastic-slab-eora-rank-admissible? (n-blocks : :fixnum) (rows : :fixnum) (cols : :fixnum)
                                         (rank : :fixnum) (elem-bytes : :fixnum := 4)) => :boolean
  (and (fx> rank 0)
       (fx< (fx+ (elastic-slab-q2-bytes n-blocks)
                 (elastic-slab-eora-factor-bytes rows cols rank elem-bytes))
            (elastic-slab-q4-equiv-bytes n-blocks))))

(def (elastic-slab-select-exec-path (tier : :symbol) (exact-lossless? : :boolean)
                                    (grammar-constrained? : :boolean) (seal-valid? : :boolean)) => :symbol
  (cond
    ((not seal-valid?) 'fail-closed)
    ((or exact-lossless? grammar-constrained?) 'exact-fp32)
    ((eq? tier 'q2-eora) 'fused-q2-eora)
    ((eq? tier 'q2-warm) 'fused-q2-warm)
    (else 'exact-fp32)))

;; ── Pure-Scheme `Q2_0_EMMU` + Deterministic Pythagorean EoRA Codec ───────────

(defstruct q2-eora-matrix
  ((rows : :fixnum) (cols : :fixnum) (n-blocks : :fixnum) (rank : :fixnum)
   (q2-u8 : :u8vector) (eora-u : :t) (eora-v : :t) (seal-u64 : :integer))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#q2-eora-matrix)

(def (elastic-slab-matrix-live-bytes (qm : q2-eora-matrix)) => :fixnum
  (using (m qm :- q2-eora-matrix)
    (fx+ (u8vector-length m.q2-u8)
         (fx+ (if (f32vector? m.eora-u) (fx* (f32vector-length m.eora-u) 4) 0)
              (if (f32vector? m.eora-v) (fx* (f32vector-length m.eora-v) 4) 0)))))

(def (%fnv64-u8-slice (h0 : :integer) (buf : :u8vector) (start : :fixnum) (end : :fixnum)) => :integer
  (let lp ((i start) (h h0))
    (if (fx>= i end)
      (bitwise-and h +u64-mask+)
      (lp (fx+ i 1) (bitwise-and (* (bitwise-xor h (u8vector-ref buf i)) 1099511628211) +u64-mask+)))))

(def (elastic-slab-q2-u8-seal (rows : :fixnum) (cols : :fixnum) (nb : :fixnum) (buf : :u8vector)) => :integer
  (let* ((h1 (fnv64-mix-int-le +fnv64-offset+ rows))
         (h2 (fnv64-mix-int-le h1 cols))
         (h3 (fnv64-mix-int-le h2 nb)))
    (%fnv64-u8-slice h3 buf 0 (u8vector-length buf))))

(def (verify-q2-eora-matrix-seal? (qm : q2-eora-matrix)) => :boolean
  (using (m qm :- q2-eora-matrix)
    (= (elastic-slab-q2-u8-seal m.rows m.cols m.n-blocks m.q2-u8) m.seal-u64)))

(def (%q2-sym-code (x : :flonum) (inv-d : :flonum)) => :fixnum
  (let ((q (fl* x inv-d)))
    (cond ((fl< q -2.0) 0) ((fl< q 0.0) 1) ((fl< q 2.0) 2) (else 3))))

(def (%q2-sym-level (code : :fixnum)) => :flonum
  (cond ((fx= code 0) -3.0) ((fx= code 1) -1.0) ((fx= code 2) 1.0) (else 3.0)))

(def (pack-matrix-q2-0-emmu (w-f32 : :f32vector) (w-off : :fixnum)
                            (rows : :fixnum) (cols : :fixnum)) => q2-eora-matrix
  (let* ((total (fx* rows cols))
         (nb    (fxquotient (fx+ total (fx- +elastic-slab-block-weights+ 1)) +elastic-slab-block-weights+))
         (buf   (make-u8vector (fx* nb +elastic-slab-q2-block-bytes+) 0)))
    (let blk-lp ((b 0))
      (when (fx< b nb)
        (let* ((wbase (fx* b +elastic-slab-block-weights+))
               (obase (fx* b +elastic-slab-q2-block-bytes+))
               (mabs  (let m-lp ((j 0) (mx 0.0))
                        (if (fx>= j +elastic-slab-block-weights+) mx
                          (let ((idx (fx+ wbase j)))
                            (if (fx>= idx total) mx
                              (let ((a (flabs (f32vector-ref w-f32 (fx+ w-off idx)))))
                                (m-lp (fx+ j 1) (if (fl> a mx) a mx))))))))
               (d-raw (fl/ mabs 3.0))
               (h16   (if (fl> d-raw 0.0) (f32->f16-rn d-raw) 0))
               (d-f16 (f16->f32 h16))
               (inv-d (if (fl> d-f16 0.0) (fl/ 1.0 d-f16) 0.0)))
          (u8-put-u16-le! buf obase h16)
          (let byte-lp ((k 0))
            (when (fx< k 8)
              (let* ((j0 (fx+ wbase (fx* k 4)))
                     (v0 (if (fx< j0 total) (f32vector-ref w-f32 (fx+ w-off j0)) 0.0))
                     (v1 (if (fx< (fx+ j0 1) total) (f32vector-ref w-f32 (fx+ w-off (fx+ j0 1))) 0.0))
                     (v2 (if (fx< (fx+ j0 2) total) (f32vector-ref w-f32 (fx+ w-off (fx+ j0 2))) 0.0))
                     (v3 (if (fx< (fx+ j0 3) total) (f32vector-ref w-f32 (fx+ w-off (fx+ j0 3))) 0.0)))
                (u8vector-set! buf (fx+ obase (fx+ 2 k))
                  (fxior (%q2-sym-code v0 inv-d)
                         (fxarithmetic-shift-left (%q2-sym-code v1 inv-d) 2)
                         (fxarithmetic-shift-left (%q2-sym-code v2 inv-d) 4)
                         (fxarithmetic-shift-left (%q2-sym-code v3 inv-d) 6)))
                (byte-lp (fx+ k 1)))))
          (blk-lp (fx+ b 1)))))
    (%elastic-slab-tel! 0 1)
    (make-q2-eora-matrix rows cols nb 0 buf #f #f (elastic-slab-q2-u8-seal rows cols nb buf))))

(def (%dequant-q2-into! (qm : q2-eora-matrix) (out : :f32vector)) => :void
  (using (m qm :- q2-eora-matrix)
    (let ((total (fx* m.rows m.cols)) (buf m.q2-u8))
      (let blk-lp ((b 0))
        (when (fx< b m.n-blocks)
          (let* ((obase (fx* b +elastic-slab-q2-block-bytes+))
                 (wbase (fx* b +elastic-slab-block-weights+))
                 (d     (f16->f32 (u8-ref-u16-le buf obase))))
            (let byte-lp ((k 0))
              (when (fx< k 8)
                (let ((pk (u8vector-ref buf (fx+ obase (fx+ 2 k)))) (j0 (fx+ wbase (fx* k 4))))
                  (when (fx< j0 total)
                    (f32vector-set! out j0 (fl* d (%q2-sym-level (fxand pk 3)))))
                  (when (fx< (fx+ j0 1) total)
                    (f32vector-set! out (fx+ j0 1) (fl* d (%q2-sym-level (fxand (fxarithmetic-shift-right pk 2) 3)))))
                  (when (fx< (fx+ j0 2) total)
                    (f32vector-set! out (fx+ j0 2) (fl* d (%q2-sym-level (fxand (fxarithmetic-shift-right pk 4) 3)))))
                  (when (fx< (fx+ j0 3) total)
                    (f32vector-set! out (fx+ j0 3) (fl* d (%q2-sym-level (fxand (fxarithmetic-shift-right pk 6) 3)))))
                  (byte-lp (fx+ k 1)))))
            (blk-lp (fx+ b 1)))))))
  (void))

(def (%normalize-f32! (v : :f32vector) (n : :fixnum)) => :boolean
  (let ((n2 (dot-f32 v 0 v 0 n)))
    (if (fl<= n2 1e-24)
      #f
      (let ((inv (fl/ 1.0 (flsqrt n2))))
        (let lp ((i 0))
          (when (fx< i n) (f32vector-set! v i (fl* (f32vector-ref v i) inv)) (lp (fx+ i 1))))
        #t))))

(def (%rt-mul-u! (res : :f32vector) (u : :f32vector) (v : :f32vector) (rows : :fixnum) (cols : :fixnum)) => :void
  (let clp ((c 0))
    (when (fx< c cols)
      (let acc ((r 0) (s 0.0))
        (if (fx>= r rows) (f32vector-set! v c s)
          (acc (fx+ r 1) (fl+ s (fl* (f32vector-ref res (fx+ (fx* r cols) c)) (f32vector-ref u r))))))
      (clp (fx+ c 1))))
  (void))

(def (%orthog-against-prev! (u : :f32vector) (um : :f32vector) (rows : :fixnum) (rk : :fixnum) (actual : :fixnum)) => :void
  (let glp ((p 0))
    (when (fx< p actual)
      (let ((proj (let dlp ((r 0) (s 0.0))
                    (if (fx>= r rows) s
                      (dlp (fx+ r 1) (fl+ s (fl* (f32vector-ref u r) (f32vector-ref um (fx+ (fx* r rk) p)))))))))
        (let slp ((r 0))
          (when (fx< r rows)
            (f32vector-set! u r (fl- (f32vector-ref u r) (fl* proj (f32vector-ref um (fx+ (fx* r rk) p)))))
            (slp (fx+ r 1)))))
      (glp (fx+ p 1))))
  (void))

;; Deterministic truncated deflated power-iteration EoRA residual fit.
(def (fit-eora-residual! (qm : q2-eora-matrix) (w-f32 : :f32vector) (w-off : :fixnum)
                         (req-rank : :fixnum)
                         iters: (iters 3)
                         enforce-q4-bound?: (enforce-q4? #f)) => :fixnum
  (using (m qm :- q2-eora-matrix)
    (let* ((rows  m.rows) (cols m.cols) (total (fx* rows cols))
           (q2-b  (u8vector-length m.q2-u8))
           (lim-b (if enforce-q4? (elastic-slab-q4-equiv-bytes m.n-blocks) (fx* total 4)))
           (rk    (let clamp ((r (fxmin req-rank (fxmin rows cols))))
                    (cond ((fx<= r 0) 0)
                          ((fx< (fx+ q2-b (elastic-slab-eora-factor-bytes rows cols r 4)) lim-b) r)
                          (else (clamp (fx- r 1)))))))
      (if (fx<= rk 0)
        (begin (set! m.rank 0) (set! m.eora-u #f) (set! m.eora-v #f) 0)
        (let ((res (make-f32vector total 0.0)) (um (make-f32vector (fx* rows rk) 0.0))
              (vm  (make-f32vector (fx* rk cols) 0.0)) (u-c (make-f32vector rows 0.0))
              (v-c (make-f32vector cols 0.0)))
          (%dequant-q2-into! qm res)
          (let lp ((i 0))
            (when (fx< i total)
              (f32vector-set! res i (fl- (f32vector-ref w-f32 (fx+ w-off i)) (f32vector-ref res i)))
              (lp (fx+ i 1))))
          (let klp ((k 0) (actual 0))
            (if (fx>= k rk)
              (begin
                (set! m.rank actual)
                (set! m.eora-u (if (fx> actual 0) um #f))
                (set! m.eora-v (if (fx> actual 0) vm #f))
                (when (fx> actual 0) (%elastic-slab-tel! 1 1))
                actual)
              (let-values (((best-r best-n2)
                            (let rlp ((r 0) (br 0) (bn 0.0))
                              (if (fx>= r rows) (values br bn)
                                (let ((n2 (dot-f32 res (fx* r cols) res (fx* r cols) cols)))
                                  (if (fl> n2 bn) (rlp (fx+ r 1) r n2) (rlp (fx+ r 1) br bn)))))))
                (if (fl<= best-n2 1e-18)
                  (klp rk actual)
                  (begin
                    (let rlp ((r 0))
                      (when (fx< r rows)
                        (f32vector-set! u-c r (dot-f32 res (fx* r cols) res (fx* best-r cols) cols))
                        (rlp (fx+ r 1))))
                    (let itlp ((it 0))
                      (when (fx< it (fxmax 1 iters))
                        (%normalize-f32! u-c rows)
                        (%rt-mul-u! res u-c v-c rows cols)
                        (let rlp ((r 0))
                          (when (fx< r rows)
                            (f32vector-set! u-c r (dot-f32 res (fx* r cols) v-c 0 cols))
                            (rlp (fx+ r 1))))
                        (%orthog-against-prev! u-c um rows rk actual)
                        (itlp (fx+ it 1))))
                    (if (not (%normalize-f32! u-c rows))
                      (klp rk actual)
                      (begin
                        (%rt-mul-u! res u-c v-c rows cols)
                        (let rlp ((r 0))
                          (when (fx< r rows)
                            (f32vector-set! um (fx+ (fx* r rk) actual) (f32vector-ref u-c r))
                            (rlp (fx+ r 1))))
                        (let clp ((c 0))
                          (when (fx< c cols)
                            (f32vector-set! vm (fx+ (fx* actual cols) c) (f32vector-ref v-c c))
                            (clp (fx+ c 1))))
                        (let rlp ((r 0))
                          (when (fx< r rows)
                            (let ((ur (f32vector-ref u-c r)) (ro (fx* r cols)))
                              (let clp ((c 0))
                                (when (fx< c cols)
                                  (f32vector-set! res (fx+ ro c)
                                    (fl- (f32vector-ref res (fx+ ro c)) (fl* ur (f32vector-ref v-c c))))
                                  (clp (fx+ c 1)))))
                            (rlp (fx+ r 1))))
                        (klp (fx+ k 1) (fx+ actual 1))))))))))))))

(def (drop-eora-factors! (qm : q2-eora-matrix)) => :fixnum
  (using (m qm :- q2-eora-matrix)
    (let ((freed (fx+ (if (f32vector? m.eora-u) (fx* (f32vector-length m.eora-u) 4) 0)
                      (if (f32vector? m.eora-v) (fx* (f32vector-length m.eora-v) 4) 0))))
      (set! m.rank 0) (set! m.eora-u #f) (set! m.eora-v #f) freed)))

(def (dequant-q2-eora-matrix-f32 (qm : q2-eora-matrix)) => :f32vector
  (using (m qm :- q2-eora-matrix)
    (let* ((rows m.rows) (cols m.cols) (out (make-f32vector (fx* rows cols) 0.0)))
      (%dequant-q2-into! qm out)
      (when (and (fx> m.rank 0) (f32vector? m.eora-u) (f32vector? m.eora-v))
        (let ((um m.eora-u) (vm m.eora-v) (rk m.rank)
              (ustr (fxquotient (f32vector-length m.eora-u) rows)))
          (let rlp ((r 0))
            (when (fx< r rows)
              (let ((ro (fx* r cols)) (uo (fx* r ustr)))
                (let clp ((c 0))
                  (when (fx< c cols)
                    (let klp ((k 0) (s (f32vector-ref out (fx+ ro c))))
                      (if (fx>= k rk) (f32vector-set! out (fx+ ro c) s)
                        (klp (fx+ k 1) (fl+ s (fl* (f32vector-ref um (fx+ uo k))
                                                   (f32vector-ref vm (fx+ (fx* k cols) c)))))))
                    (clp (fx+ c 1)))))
              (rlp (fx+ r 1))))))
      out)))

;; Zero-Allocation Fused `Q2_0_EMMU + EoRA` Matvec (`y = Q2(W)*x + U*(V*x)`).
(def (q2-eora-matvec-f32! (qm : q2-eora-matrix) (x : :f32vector)
                          (out : :f32vector) (scratch-vx : :f32vector)) => :void
  (using (m qm :- q2-eora-matrix)
    (let ((rows m.rows) (cols m.cols) (buf m.q2-u8))
      (let zlp ((r 0)) (when (fx< r rows) (f32vector-set! out r 0.0) (zlp (fx+ r 1))))
      (let blk-lp ((b 0) (r 0) (c 0))
        (when (fx< b m.n-blocks)
          (let* ((obase (fx* b +elastic-slab-q2-block-bytes+))
                 (d     (f16->f32 (u8-ref-u16-le buf obase))))
            (let byte-lp ((k 0) (rr r) (cc c))
              (if (fx>= k 8) (blk-lp (fx+ b 1) rr cc)
                (let ((pk (u8vector-ref buf (fx+ obase (fx+ 2 k)))))
                  (let sub-lp ((q 0) (cr rr) (cc2 cc))
                    (if (or (fx>= q 4) (fx>= cr rows)) (byte-lp (fx+ k 1) cr cc2)
                      (let ((wv (fl* d (%q2-sym-level (fxand (fxarithmetic-shift-right pk (fx* q 2)) 3)))))
                        (f32vector-set! out cr (fl+ (f32vector-ref out cr) (fl* wv (f32vector-ref x cc2))))
                        (let ((nc (fx+ cc2 1)))
                          (if (fx>= nc cols)
                            (sub-lp (fx+ q 1) (fx+ cr 1) 0)
                            (sub-lp (fx+ q 1) cr nc))))))))))))
      (when (and (fx> m.rank 0) (f32vector? m.eora-u) (f32vector? m.eora-v))
        (let* ((rk m.rank) (um m.eora-u) (vm m.eora-v) (ustr (fxquotient (f32vector-length um) rows)))
          (let klp ((k 0))
            (when (fx< k rk) (f32vector-set! scratch-vx k (dot-f32 vm (fx* k cols) x 0 cols)) (klp (fx+ k 1))))
          (let rlp ((r 0))
            (when (fx< r rows)
              (let ((uo (fx* r ustr)))
                (let acc ((k 0) (s (f32vector-ref out r)))
                  (if (fx>= k rk) (f32vector-set! out r s)
                    (acc (fx+ k 1) (fl+ s (fl* (f32vector-ref um (fx+ uo k)) (f32vector-ref scratch-vx k)))))))
              (rlp (fx+ r 1))))))))
  (void))

;; ── Physical Elastic MoE Slab Store + Bounded Direct-Ring ────────────────────

(defstruct physical-expert-slab
  ((layer : :fixnum) (eid : :fixnum) (tier : :symbol)
   (hot-gate : :t) (hot-up : :t) (hot-down : :t)
   (q2-gate : :t) (q2-up : :t) (q2-down : :t)
   (cold-offset : :integer) (cold-bytes : :fixnum) (cold-seal-u64 : :integer) (seal-valid? : :boolean))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#physical-expert-slab)

(defstruct physical-elastic-moe-store
  ((proto : :t) (n-layers : :fixnum) (n-experts : :fixnum) (hdim : :fixnum) (moed : :fixnum)
   (eora-rank : :fixnum) (power-iters : :fixnum) (ring-cap-bytes : :fixnum) (ring-u8 : :u8vector)
   (backing-path : :string) (backing-dev : :t) (backing-size : :integer) (backing-open? : :boolean)
   (slabs : :vector) (scratch-vx : :f32vector)
   (q2-packs : :fixnum) (eora-fits : :fixnum) (hot-drops : :fixnum) (eora-drops : :fixnum)
   (cold-drops : :fixnum) (cold-direct-reads : :fixnum) (cold-ring-chunks : :fixnum)
   (fused-q2-eora-execs : :fixnum) (fused-q2-warm-execs : :fixnum) (exact-fp32-execs : :fixnum)
   (seal-rejects : :fixnum) (physical-bytes-freed : :integer))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#physical-elastic-moe-store)

(def (physical-elastic-moe-slab-live-bytes (sl : physical-expert-slab)) => :fixnum
  (using (s sl :- physical-expert-slab)
    (fx+ (if (f32vector? s.hot-gate) (fx* (f32vector-length s.hot-gate) 4) 0)
         (fx+ (if (f32vector? s.hot-up) (fx* (f32vector-length s.hot-up) 4) 0)
              (fx+ (if (f32vector? s.hot-down) (fx* (f32vector-length s.hot-down) 4) 0)
                   (fx+ (if (q2-eora-matrix? s.q2-gate) (elastic-slab-matrix-live-bytes s.q2-gate) 0)
                        (fx+ (if (q2-eora-matrix? s.q2-up) (elastic-slab-matrix-live-bytes s.q2-up) 0)
                             (if (q2-eora-matrix? s.q2-down) (elastic-slab-matrix-live-bytes s.q2-down) 0))))))))

(def (physical-elastic-moe-store-live-bytes (store : physical-elastic-moe-store)) => :integer
  (using (st store :- physical-elastic-moe-store)
    (let llp ((l 0) (tot 0))
      (if (fx>= l st.n-layers) tot
        (let ((svec (vector-ref st.slabs l)))
          (let elp ((e 0) (acc tot))
            (if (fx>= e st.n-experts) (llp (fx+ l 1) acc)
              (elp (fx+ e 1) (+ acc (physical-elastic-moe-slab-live-bytes (vector-ref svec e)))))))))))

(def (physical-elastic-moe-slab-ref (store : physical-elastic-moe-store) (layer : :fixnum) (eid : :fixnum))
  (using (st store :- physical-elastic-moe-store)
    (and (fx>= layer 0) (fx< layer st.n-layers) (fx>= eid 0) (fx< eid st.n-experts)
         (vector-ref (vector-ref st.slabs layer) eid))))

(def (create-physical-elastic-moe-store (n-layers : :fixnum) (n-experts : :fixnum)
                                        (hdim : :fixnum) (moed : :fixnum)
                                        eora-rank: (rk-opt #f) power-iters: (it-opt #f)
                                        ring-cap-bytes: (rcap-opt #f) backing-path: (bpath "")
                                        proto: (proto PhysicalElasticMoeSlabProto.))
  => physical-elastic-moe-store
  (let* ((nl   (fxmax 1 n-layers)) (ne (fxmax 1 n-experts))
         (rk   (fxmax 0 (or rk-opt (:- (.@ proto default-eora-rank) :fixnum))))
         (its  (fxmax 1 (or it-opt (:- (.@ proto default-power-iters) :fixnum))))
         (rcap (fxmax 1024 (or rcap-opt (:- (.@ proto default-ring-cap-bytes) :fixnum))))
         (ring (make-u8vector rcap 0))
         (dev  (if (and (string? bpath) (fx> (string-length bpath) 0)) (host-block-device-open bpath #t) #f))
         (lvec (make-vector nl #f)))
    (let llp ((l 0))
      (when (fx< l nl)
        (let ((svec (make-vector ne #f)))
          (let elp ((e 0))
            (when (fx< e ne)
              (vector-set! svec e (make-physical-expert-slab l e 'cold-unloaded #f #f #f #f #f #f 0 0 0 #t))
              (elp (fx+ e 1))))
          (vector-set! lvec l svec))
        (llp (fx+ l 1))))
    (make-physical-elastic-moe-store
      proto nl ne hdim moed rk its rcap ring bpath dev 0 (and dev #t)
      lvec (make-f32vector (fxmax 1 rk) 0.0) 0 0 0 0 0 0 0 0 0 0 0 0)))

(def (physical-elastic-moe-store-close! (store : physical-elastic-moe-store)) => :void
  (using (st store :- physical-elastic-moe-store)
    (when (and st.backing-open? st.backing-dev)
      (host-block-device-close! st.backing-dev)
      (set! st.backing-open? #f) (set! st.backing-dev #f)))
  (void))

(def (%write-expert-cold-backing! (store : physical-elastic-moe-store) (sl : physical-expert-slab)
                                  (wg : :f32vector) (wu : :f32vector) (wd : :f32vector)) => :void
  (using (st store :- physical-elastic-moe-store)
    (when (and st.backing-open? st.backing-dev)
      (let* ((n1 (f32vector-length wg)) (n2 (f32vector-length wu)) (n3 (f32vector-length wd))
             (tot-f (fx+ n1 (fx+ n2 n3))) (tot-b (fx* tot-f 4)) (off0 st.backing-size)
             (ring st.ring-u8) (rcap (fxmax 4 (fx* (fxquotient st.ring-cap-bytes 4) 4)))
             (h (fnv64-mix-int-le (fnv64-mix-int-le +fnv64-offset+ (physical-expert-slab-layer sl))
                                  (physical-expert-slab-eid sl))))
        (host-block-device-seek st.backing-dev off0 'set)
        (let flp ((fi 0) (hash-acc h))
          (if (fx>= fi tot-f)
            (begin (set! st.backing-size (+ off0 tot-b))
                   (set! (physical-expert-slab-cold-offset sl) off0)
                   (set! (physical-expert-slab-cold-bytes sl) tot-b)
                   (set! (physical-expert-slab-cold-seal-u64 sl) hash-acc))
            (let* ((ch-f (fxmin (fx- tot-f fi) (fxquotient rcap 4))) (ch-b (fx* ch-f 4)))
              (let plp ((k 0))
                (when (fx< k ch-f)
                  (let* ((idx (fx+ fi k))
                         (val (cond ((fx< idx n1) (f32vector-ref wg idx))
                                    ((fx< idx (fx+ n1 n2)) (f32vector-ref wu (fx- idx n1)))
                                    (else (f32vector-ref wd (fx- idx (fx+ n1 n2)))))))
                    (u8-put-f32-le! ring (fx* k 4) val))
                  (plp (fx+ k 1))))
              (host-block-device-write st.backing-dev ring 0 ch-b)
              (flp (fx+ fi ch-f) (%fnv64-u8-slice hash-acc ring 0 ch-b))))))))
  (void))

(def (%read-expert-cold-backing! (store : physical-elastic-moe-store) (sl : physical-expert-slab))
  (using (st store :- physical-elastic-moe-store)
    (using (s sl :- physical-expert-slab)
      (let* ((tot-b s.cold-bytes) (off0 s.cold-offset)
             (rcap (fxmax 4 (fx* (fxquotient st.ring-cap-bytes 4) 4))))
        (if (or (not st.backing-open?) (not st.backing-dev)
                (fx<= tot-b 0) (< off0 0) (> (+ off0 tot-b) st.backing-size))
          (begin (set! s.seal-valid? #f) (set! st.seal-rejects (fx+ st.seal-rejects 1)) (%elastic-slab-tel! 6 1)
                 (values #f #f #f #f))
          (let* ((n1 (fx* st.moed st.hdim)) (n2 n1) (n3 (fx* st.hdim st.moed))
                 (wg (make-f32vector n1 0.0)) (wu (make-f32vector n2 0.0)) (wd (make-f32vector n3 0.0))
                 (ring st.ring-u8)
                 (h0 (fnv64-mix-int-le (fnv64-mix-int-le +fnv64-offset+ s.layer) s.eid)))
            (host-block-device-seek st.backing-dev off0 'set)
            (let lp ((done-b 0) (hash-acc h0))
              (if (fx>= done-b tot-b)
                (if (= hash-acc s.cold-seal-u64)
                  (begin (set! st.cold-direct-reads (fx+ st.cold-direct-reads 1)) (%elastic-slab-tel! 5 1)
                         (values #t wg wu wd))
                  (begin (set! s.seal-valid? #f) (set! st.seal-rejects (fx+ st.seal-rejects 1)) (%elastic-slab-tel! 6 1)
                         (values #f #f #f #f)))
                (let* ((ch-b (fxmin (fx- tot-b done-b) rcap))
                       (got  (host-block-device-read st.backing-dev ring 0 ch-b)))
                  (if (or (not (fixnum? got)) (not (fx= got ch-b)))
                    (begin (set! s.seal-valid? #f) (set! st.seal-rejects (fx+ st.seal-rejects 1)) (%elastic-slab-tel! 6 1)
                           (values #f #f #f #f))
                    (let ((fi0 (fxquotient done-b 4)) (ch-f (fxquotient ch-b 4)))
                      (set! st.cold-ring-chunks (fx+ st.cold-ring-chunks 1))
                      (let ulp ((k 0))
                        (when (fx< k ch-f)
                          (let ((idx (fx+ fi0 k)) (v (u8-ref-f32-le ring (fx* k 4))))
                            (cond ((fx< idx n1) (f32vector-set! wg idx v))
                                  ((fx< idx (fx+ n1 n2)) (f32vector-set! wu (fx- idx n1) v))
                                  (else (f32vector-set! wd (fx- idx (fx+ n1 n2)) v))))
                          (ulp (fx+ k 1))))
                      (lp (fx+ done-b ch-b) (%fnv64-u8-slice hash-acc ring 0 ch-b)))))))))))))

(def (%copy-f32-slice (src : :f32vector) (off : :fixnum) (len : :fixnum)) => :f32vector
  (let ((dst (make-f32vector len 0.0))) (subf32vector-move! src off (fx+ off len) dst 0) dst))

(def (physical-elastic-moe-bind-model-weights! (store : physical-elastic-moe-store) (bank : intent-moe-bank)
                                               (layers-vec : :vector) (get-wg-fn : :procedure)
                                               (get-wu-fn : :procedure) (get-wd-fn : :procedure))
  => physical-elastic-moe-store
  (using (st store :- physical-elastic-moe-store)
    (let ((n1 (fx* st.moed st.hdim)) (n3 (fx* st.hdim st.moed)))
      (let llp ((l 0))
        (when (fx< l st.n-layers)
          (let* ((lw (vector-ref layers-vec l)) (wg (get-wg-fn lw)) (wu (get-wu-fn lw)) (wd (get-wd-fn lw)))
            (let elp ((e 0))
              (when (fx< e st.n-experts)
                (let* ((sl (physical-elastic-moe-slab-ref store l e))
                       (bs (intent-moe-slot-ref bank l e))
                       (ti (if bs (intent-moe-slot-tier bs) 'cold-unloaded))
                       (eg (%copy-f32-slice wg (fx* e n1) n1))
                       (eu (%copy-f32-slice wu (fx* e n1) n1))
                       (ed (%copy-f32-slice wd (fx* e n3) n3)))
                  (%write-expert-cold-backing! store sl eg eu ed)
                  (set! (physical-expert-slab-tier sl) ti)
                  (if (or (eq? ti 'base-core) (eq? ti 'hot-resident))
                    (begin (set! (physical-expert-slab-hot-gate sl) eg)
                           (set! (physical-expert-slab-hot-up sl)   eu)
                           (set! (physical-expert-slab-hot-down sl) ed))
                    (begin (set! (physical-expert-slab-hot-gate sl) #f)
                           (set! (physical-expert-slab-hot-up sl)   #f)
                           (set! (physical-expert-slab-hot-down sl) #f))))
                (elp (fx+ e 1)))))
          (llp (fx+ l 1))))
      (set! (intent-moe-bank-physical-slab-store bank) store)
      (set! (intent-moe-bank-slab-transition-fn bank)
            (lambda (layer eid old-tier new-tier)
              (physical-elastic-moe-transition-slot! store layer eid old-tier new-tier)))))
  store)

(def (physical-elastic-moe-transition-slot! (store : physical-elastic-moe-store)
                                            (layer : :fixnum) (eid : :fixnum)
                                            (old-tier : :symbol) (new-tier : :symbol)) => :fixnum
  (let ((sl (physical-elastic-moe-slab-ref store layer eid)))
    (if (or (not sl) (eq? old-tier new-tier))
      0
      (using (st store :- physical-elastic-moe-store)
        (using (s sl :- physical-expert-slab)
          (let ((before (physical-elastic-moe-slab-live-bytes sl)))
            (cond
              ((eq? new-tier 'q2-eora)
               (when (and (f32vector? s.hot-gate) (f32vector? s.hot-up) (f32vector? s.hot-down))
                 (let ((qg (pack-matrix-q2-0-emmu s.hot-gate 0 st.moed st.hdim))
                       (qu (pack-matrix-q2-0-emmu s.hot-up   0 st.moed st.hdim))
                       (qd (pack-matrix-q2-0-emmu s.hot-down 0 st.hdim st.moed)))
                   (when (fx> st.eora-rank 0)
                     (fit-eora-residual! qg s.hot-gate 0 st.eora-rank iters: st.power-iters)
                     (fit-eora-residual! qu s.hot-up   0 st.eora-rank iters: st.power-iters)
                     (fit-eora-residual! qd s.hot-down 0 st.eora-rank iters: st.power-iters)
                     (set! st.eora-fits (fx+ st.eora-fits 3)))
                   (set! st.q2-packs (fx+ st.q2-packs 3))
                   (set! s.q2-gate qg) (set! s.q2-up qu) (set! s.q2-down qd)
                   (set! s.hot-gate #f) (set! s.hot-up #f) (set! s.hot-down #f)
                   (set! st.hot-drops (fx+ st.hot-drops 1))))
               (set! s.tier 'q2-eora))
              ((eq? new-tier 'q2-warm)
               (when (q2-eora-matrix? s.q2-gate) (drop-eora-factors! s.q2-gate))
               (when (q2-eora-matrix? s.q2-up)   (drop-eora-factors! s.q2-up))
               (when (q2-eora-matrix? s.q2-down) (drop-eora-factors! s.q2-down))
               (set! s.hot-gate #f) (set! s.hot-up #f) (set! s.hot-down #f)
               (set! st.eora-drops (fx+ st.eora-drops 1))
               (set! s.tier 'q2-warm))
              ((eq? new-tier 'cold-unloaded)
               (set! s.hot-gate #f) (set! s.hot-up #f) (set! s.hot-down #f)
               (set! s.q2-gate  #f) (set! s.q2-up  #f) (set! s.q2-down  #f)
               (set! st.cold-drops (fx+ st.cold-drops 1))
               (set! s.tier 'cold-unloaded))
              ((or (eq? new-tier 'hot-resident) (eq? new-tier 'base-core))
               (when (not (f32vector? s.hot-gate))
                 (let-values (((ok? wg wu wd) (%read-expert-cold-backing! store sl)))
                   (when ok?
                     (set! s.hot-gate wg) (set! s.hot-up wu) (set! s.hot-down wd)
                     (set! s.q2-gate #f) (set! s.q2-up #f) (set! s.q2-down #f)
                     (set! s.seal-valid? #t))))
               (set! s.tier new-tier)))
            (let* ((after (physical-elastic-moe-slab-live-bytes sl))
                   (freed (fxmax 0 (fx- before after))))
              (when (fx> freed 0)
                (set! st.physical-bytes-freed (+ st.physical-bytes-freed freed))
                (%elastic-slab-tel! 7 (fxmax 1 (fxquotient freed 1024))))
              freed)))))))

(def (%exec-exact-f32-expert! (wg : :f32vector) (wu : :f32vector) (wd : :f32vector)
                              (xb : :f32vector) (gate-b : :f32vector) (up-b : :f32vector)
                              (act-b : :f32vector) (tmp-o : :f32vector)
                              (hdim : :fixnum) (moed : :fixnum) (act-fn : :procedure)) => :void
  (let rlp ((r 0))
    (when (fx< r moed)
      (f32vector-set! gate-b r (dot-f32 wg (fx* r hdim) xb 0 hdim))
      (f32vector-set! up-b   r (dot-f32 wu (fx* r hdim) xb 0 hdim))
      (rlp (fx+ r 1))))
  (act-fn gate-b up-b act-b moed)
  (let rlp ((r 0))
    (when (fx< r hdim) (f32vector-set! tmp-o r (dot-f32 wd (fx* r moed) act-b 0 moed)) (rlp (fx+ r 1))))
  (void))

(def (physical-elastic-moe-exec-expert! (store : physical-elastic-moe-store) (bank : intent-moe-bank)
                                        (layer : :fixnum) (eid : :fixnum)
                                        (xb : :f32vector) (gate-b : :f32vector) (up-b : :f32vector)
                                        (act-b : :f32vector) (tmp-o : :f32vector)
                                        (act-fn : :procedure) (grammar-constrained? : :boolean)) => :symbol
  (let* ((sl    (physical-elastic-moe-slab-ref store layer eid))
         (bslot (intent-moe-slot-ref bank layer eid))
         (tier  (if bslot (intent-moe-slot-tier bslot) 'cold-unloaded))
         (exact? (intent-moe-bank-exact-lossless? bank)))
    (if (not sl)
      'fail-closed
      (using (st store :- physical-elastic-moe-store)
        (using (s sl :- physical-expert-slab)
          (let* ((q2-ok? (if (or (eq? tier 'q2-eora) (eq? tier 'q2-warm))
                           (and (q2-eora-matrix? s.q2-gate) (q2-eora-matrix? s.q2-up) (q2-eora-matrix? s.q2-down)
                                (verify-q2-eora-matrix-seal? s.q2-gate)
                                (verify-q2-eora-matrix-seal? s.q2-up)
                                (verify-q2-eora-matrix-seal? s.q2-down))
                           #t))
                 (path   (elastic-slab-select-exec-path tier exact? grammar-constrained? (and s.seal-valid? q2-ok?))))
            (cond
              ((eq? path 'fail-closed)
               (set! st.seal-rejects (fx+ st.seal-rejects 1)) (%elastic-slab-tel! 6 1)
               (error "physical-elastic-moe-exec-expert!: fail-closed seal violation" layer eid))
              ((or (eq? path 'fused-q2-eora) (eq? path 'fused-q2-warm))
               (q2-eora-matvec-f32! s.q2-gate xb gate-b st.scratch-vx)
               (q2-eora-matvec-f32! s.q2-up   xb up-b   st.scratch-vx)
               (act-fn gate-b up-b act-b st.moed)
               (q2-eora-matvec-f32! s.q2-down act-b tmp-o st.scratch-vx)
               (if (eq? path 'fused-q2-eora)
                 (begin (set! st.fused-q2-eora-execs (fx+ st.fused-q2-eora-execs 1)) (%elastic-slab-tel! 2 1))
                 (begin (set! st.fused-q2-warm-execs (fx+ st.fused-q2-warm-execs 1)) (%elastic-slab-tel! 3 1)))
               path)
              (else
               (set! st.exact-fp32-execs (fx+ st.exact-fp32-execs 1)) (%elastic-slab-tel! 4 1)
               (if (and (f32vector? s.hot-gate) (f32vector? s.hot-up) (f32vector? s.hot-down))
                 (%exec-exact-f32-expert! s.hot-gate s.hot-up s.hot-down
                                          xb gate-b up-b act-b tmp-o st.hdim st.moed act-fn)
                 (let-values (((ok? wg wu wd) (%read-expert-cold-backing! store sl)))
                   (if (not ok?)
                     (error "physical-elastic-moe-exec-expert!: cold direct-ring seal failure" layer eid)
                     (%exec-exact-f32-expert! wg wu wd xb gate-b up-b act-b tmp-o st.hdim st.moed act-fn))))
               'exact-fp32))))))))

(def (physical-elastic-moe-store-stats (store : physical-elastic-moe-store)) => :list
  (using (st store :- physical-elastic-moe-store)
    (list (cons 'live-physical-bytes  (physical-elastic-moe-store-live-bytes store))
          (cons 'ring-cap-bytes       st.ring-cap-bytes)
          (cons 'backing-size         st.backing-size)
          (cons 'q2-packs             st.q2-packs)
          (cons 'eora-fits            st.eora-fits)
          (cons 'hot-drops            st.hot-drops)
          (cons 'eora-drops           st.eora-drops)
          (cons 'cold-drops           st.cold-drops)
          (cons 'cold-direct-reads    st.cold-direct-reads)
          (cons 'cold-ring-chunks     st.cold-ring-chunks)
          (cons 'fused-q2-eora-execs  st.fused-q2-eora-execs)
          (cons 'fused-q2-warm-execs  st.fused-q2-warm-execs)
          (cons 'exact-fp32-execs     st.exact-fp32-execs)
          (cons 'seal-rejects         st.seal-rejects)
          (cons 'physical-bytes-freed st.physical-bytes-freed))))
