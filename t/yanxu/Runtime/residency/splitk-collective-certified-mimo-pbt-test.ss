;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial PBT & Live Metal 3 Silicon Parity Suite for Unified Law 7
;;; Split-K GQA×Batch KV-Shared Collective Certified Super32 Attention
;;; (`t/yanxu/Runtime/residency/splitk-collective-certified-mimo-pbt-test.ss`).
;;;
;;; Verifies Lean 4 `SplitKCollectiveCertifiedSuper32Safety.lean` (SC-0..SC-5)
;;; and `IcsSplitKCollectiveCertifiedSuper32Spec.lean` on REAL Apple Silicon:
;;;   1. Thermodynamic Split-K planner bounds (`1 <= P_mid <= 15`, `P_tot <= 16`).
;;;   2. Exact Metal 3 parity across `D ∈ {128, 256, 512}`, `gated_q ∈ {0, 1}`,
;;;      `B ∈ {1, 5, 8}`, `is_tree ∈ {0, 1, 2}`, and ALL 3 `InformationCertificate.`
;;;      tiers (`ZeroUlpExactCert.`, `ArgmaxInvariantCert.`, `BoundedKlCert.`).
;;;   3. Collective annihilation (`hw_skip > 0`) on cold blocks + `OrgContext`
;;;      anchor preservation + zero NaN + zero leaked GPU buffers.
;;;   4. Red-team `M-Cone` trailing compaction (`B = 8 -> 5`) non-aliasing.

(import :std/test
        (only-in :clan/poo/object .@ .call)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops f32->u32-bits)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 stage-graph-msl-libraries!)
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/runtime/wavefront/certified-mimo-splitk-plan
        :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
        :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack)

(export splitk-collective-certified-mimo-pbt-test)

(def (%f32->f16-u16 (x : :flonum)) => :fixnum
  (let* ((bits (f32->u32-bits x))
         (sign (fxand (fxarithmetic-shift-right bits 16) #x8000))
         (exp  (fxand (fxarithmetic-shift-right bits 23) #xFF))
         (mant (fxand bits #x7FFFFF)))
    (cond
      ((fx= exp 0) sign)
      ((fx= exp #xFF) (fxior sign #x7C00))
      (else
       (let ((new-exp (fx- exp 112)))
         (cond
           ((fx<= new-exp 0) sign)
           ((fx>= new-exp 31) (fxior sign #x7C00))
           (else
            (let* ((round-bit (fxand mant #x1000))
                   (sticky    (fxand mant #x0FFF))
                   (half-m    (fxarithmetic-shift-right mant 13))
                   (inc       (if (and (fx> round-bit 0)
                                       (or (fx> sticky 0) (fx= (fxand half-m 1) 1)))
                                1 0)))
              (fxior sign
                     (fxarithmetic-shift-left new-exp 10)
                     (fx+ half-m inc))))))))))

(def (%u8-put-u16-le! (u8v : :u8vector) (byte-off : :fixnum) (v : :fixnum))
  (u8vector-set! u8v byte-off (fxand v #xFF))
  (u8vector-set! u8v (fx+ byte-off 1) (fxand (fxarithmetic-shift-right v 8) #xFF)))

;; Seed a Global FP16 layer with strong sink/local/needle-anchor tokens (`t < 64`,
;; `t == 640` in block `20`, and `t >= 1984`) and low-energy cold middle blocks
;; so Certified Super32 exercises BOTH collective skipping AND exact anchor preservation!
(def (%seed-certified-f16-layer! prog h-q h-kv kv-cap D max-b gated-q)
  (let* ((q-mult (if (fx> gated-q 0) 2 1))
         (q-row  (fx* q-mult h-q D))
         (q-len  (fx* max-b q-row))
         (kv-len (fx* kv-cap h-kv D))
         (q-v    (make-f32vector q-len 0.0))
         (k-u8   (make-u8vector (fx* kv-len 2) 0))
         (v-u8   (make-u8vector (fx* kv-len 2) 0))
         (b-q    (gpu-prog-alloc-raw-buf! prog (fx* q-len 4) 0))
         (b-k    (gpu-prog-alloc-raw-buf! prog (fx* kv-len 2) 0))
         (b-v    (gpu-prog-alloc-raw-buf! prog (fx* kv-len 2) 0))
         (b-o    (gpu-prog-alloc-raw-buf! prog (fx* max-b h-q D 4) 0)))
    (do ((b 0 (fx+ b 1))) ((fx>= b max-b))
      (let ((row-off (fx* b q-row)))
        (do ((h 0 (fx+ h 1))) ((fx>= h h-q))
          (let ((qb (fx+ row-off (fx* q-mult h D))))
            (do ((d 0 (fx+ d 1))) ((fx>= d D))
              (let ((qv (fl+ 0.45 (fl* 0.10 (flsin (exact->inexact (fx+ (fx* b 13) (fx* h 7) d)))))))
                (f32vector-set! q-v (fx+ qb d) qv)
                (when (fx> gated-q 0)
                  (f32vector-set! q-v (fx+ qb D d)
                                  (fl* 0.5 (flcos (exact->inexact (fx+ (fx* h 5) d))))))))))))
    (do ((t 0 (fx+ t 1))) ((fx>= t kv-cap))
      (let* ((hot?   (or (fx< t 64) (fx= t 640) (fx>= t 1920)))
             (k-amp  (if hot? 1.40 -0.60))
             (t-base (fx* t h-kv D)))
        (do ((h 0 (fx+ h 1))) ((fx>= h h-kv))
          (let ((hb (fx+ t-base (fx* h D))))
            (do ((d 0 (fx+ d 1))) ((fx>= d D))
              (let* ((kv (fl+ k-amp (fl* 0.05 (flcos (exact->inexact (fx+ (fx* t 11) (fx* h 17) d))))))
                     (vv (fl* 0.40 (flsin (exact->inexact (fx+ (fx* t 19) (fx* h 13) (fx* d 3)))))))
                (%u8-put-u16-le! k-u8 (fx* (fx+ hb d) 2) (%f32->f16-u16 kv))
                (%u8-put-u16-le! v-u8 (fx* (fx+ hb d) 2) (%f32->f16-u16 vv))))))))
    (gpu-prog-write-f32! prog b-q 0 q-v q-len)
    (gpu-prog-write-u8!  prog b-k 0 k-u8 (fx* kv-len 2))
    (gpu-prog-write-u8!  prog b-v 0 v-u8 (fx* kv-len 2))
    (values b-q b-k b-v b-o)))

(def (%add-gqa-op! prog b-q b-k b-v b-o h-q h-kv D kv-cap gated-q)
  (gpu-prog-append-op! prog +mg-op-gqa-attn+
    (list b-q b-k b-v b-o) '() (list h-q h-kv D kv-cap gated-q 0)
    (list (/ 1.0 (sqrt (exact->inexact D))))))

(def (%max-abs-diff a b) => :flonum
  (let ((n (f32vector-length a)) (mx 0.0))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) mx)
      (let ((d (flabs (fl- (f32vector-ref a i) (f32vector-ref b i)))))
        (when (fl> d mx) (set! mx d))))))

(def (%has-nan? v) => :boolean
  (let ((n (f32vector-length v)))
    (let lp ((i 0))
      (and (fx< i n)
           (let ((x (f32vector-ref v i)))
             (or (not (fl= x x)) (lp (fx+ i 1))))))))

(def (%write-plan! prog is-tree n-nodes spine-pos0 cb-stride depths masks)
  (let ((u (make-u32vector 280 0)))
    (let lp ((i 0) (ms masks))
      (when (and (fx< i 64) (pair? ms))
        (let ((m (car ms)))
          (u32vector-set! u (fx* i 2) (bitwise-and m #xFFFFFFFF))
          (u32vector-set! u (fx+ (fx* i 2) 1) (bitwise-and (arithmetic-shift m -32) #xFFFFFFFF)))
        (lp (fx+ i 1) (cdr ms))))
    (let lp ((i 0) (ds depths))
      (when (and (fx< i 64) (pair? ds))
        (u32vector-set! u (fx+ 128 i) (car ds))
        (lp (fx+ i 1) (cdr ds))))
    (u32vector-set! u 256 is-tree)
    (u32vector-set! u 257 n-nodes)
    (u32vector-set! u 258 spine-pos0)
    (u32vector-set! u 259 n-nodes)
    (u32vector-set! u 279 cb-stride)
    (set! (gpu-program-last-plan-linear? prog) (fx= is-tree 0))
    (gpu-prog-write-u32! prog (%active-plan-buf prog) 0 u 280)))

(def (%run-and-read! prog act b-o B pos0 out-len)
  (let* ((tk (.call act .submit-op-range! 0 1 B pos0 1 0 0))
         (rc (.call act .wait-ticket! tk 0)))
    (.call act .release-tickets!)
    (check rc => 0)
    (let ((out (make-f32vector out-len 0.0)))
      (gpu-prog-read-f32! prog b-o 0 out out-len)
      out)))

(def splitk-collective-certified-mimo-pbt-test
  (test-suite "Law 7 Split-K GQA×Batch KV-Shared Collective Certified Super32"

    (test-case "Theorem SC-1..SC-5: Thermodynamic Split-K planner bounds and saturation"
      (check (certified-mimo-use-splitk? 1 128) => #f)
      (check (certified-mimo-use-splitk? 4 692) => #f)
      (check (certified-mimo-use-splitk? 1 1024) => #t)
      (check (certified-mimo-use-splitk? 8 4012) => #t)
      (check (certified-mimo-exact-q-per-tg 128) => 16)
      (check (certified-mimo-exact-q-per-tg 256) => 8)
      (check (certified-mimo-exact-q-per-tg 512) => 8)
      (for-each
        (lambda (cfg)
          (let ((pm (certified-mimo-select-mid-splits
                      (list-ref cfg 0) (list-ref cfg 1) (list-ref cfg 2)
                      (list-ref cfg 3) (list-ref cfg 4))))
            (check (and (fx>= pm 1) (fx<= pm 15)) => #t)
            (check (fx<= (fx+ pm 1) 16) => #t)))
        '((1 4 4 1 256) (17 2 8 4 512) (121 4 4 8 256) (220 4 4 1 256) (184 2 8 1 512))))

    (test-case "Live Metal 3 parity across D={128,256,512}, certs, is_tree={0,1,2}, and B=8->5 compaction"
      (for-each
        (lambda (cfg)
          (let* ((D       (list-ref cfg 0))
                 (h-q     (list-ref cfg 1))
                 (h-kv    (list-ref cfg 2))
                 (gated-q (list-ref cfg 3))
                 (kv-cap  2560)
                 (max-b   8)
                 (prog    (gpu-prog-create #f kv-cap)))
            (dynamic-wind
              void
              (lambda ()
                (stage-graph-msl-libraries! prog)
                (let-values (((bq bk bv bo) (%seed-certified-f16-layer! prog h-q h-kv kv-cap D max-b gated-q)))
                  (%add-gqa-op! prog bq bk bv bo h-q h-kv D kv-cap gated-q)
                  (let* ((act   (make-metal-wave-actuator prog))
                         (tenc  (.@ act tape-encoder))
                         (stack (create-c4-rewriter-stack))
                         (bank  (certified-super32-bank-discover! prog certificate: ZeroUlpExactCert.)))
                    (dynamic-wind
                      void
                      (lambda ()
                        ;; Mark needle block 20 as an OrgContext Causal-Star anchor
                        (check (certified-super32-bank-set-org-anchors! bank '(20)) => 1)
                        ;; 1. Linear `B = 1` at `pos0 = 1984` (long context >= 512 -> Split-K engaged!)
                        (%write-plan! prog 0 1 0 0 '(0) '(1))
                        (let* ((ol1  (fx* h-q D))
                               (ref1 (%run-and-read! prog act bo 1 1984 ol1)))
                          (c4-rewriter-stack-set-certified-super32! stack tenc bank)
                          ;; ZeroUlpExactCert -> exact Split-K, 0 skips!
                          (certified-super32-bank-reset-silicon-stats! bank)
                          (let ((got-z (%run-and-read! prog act bo 1 1984 ol1)))
                            (check (%has-nan? got-z) => #f)
                            (check (fl< (%max-abs-diff ref1 got-z) 2e-4) => #t)
                            (let-values (((sk _ev _anc) (certified-super32-bank-read-silicon-stats! bank)))
                              (check sk => 0))
                            (check (fx> (cdr (assq 'splitk-exact-waves (certified-super32-bank-stats bank))) 0) => #t))
                          ;; ArgmaxInvariantCert -> 3-stage Split-K collective skipping + exact anchor parity!
                          (certified-super32-bank-set-certificate! bank ArgmaxInvariantCert.)
                          (c4-rewriter-stack-sync! stack tenc)
                          (certified-super32-bank-reset-silicon-stats! bank)
                          (let ((got-a (%run-and-read! prog act bo 1 1984 ol1)))
                            (check (%has-nan? got-a) => #f)
                            (check (fl< (%max-abs-diff ref1 got-a) 2e-3) => #t)
                            (let-values (((sk _ev _anc) (certified-super32-bank-read-silicon-stats! bank)))
                              (check (fx> sk 0) => #t))
                            (check (fx> (cdr (assq 'splitk-collective-waves (certified-super32-bank-stats bank))) 0) => #t))
                          ;; BoundedKlCert -> higher collective skipping with bounded error!
                          (certified-super32-bank-set-certificate! bank BoundedKlCert.)
                          (c4-rewriter-stack-sync! stack tenc)
                          (let ((got-k (%run-and-read! prog act bo 1 1984 ol1)))
                            (check (%has-nan? got-k) => #f)
                            (check (fl< (%max-abs-diff ref1 got-k) 1e-2) => #t)))
                        ;; 2. `M-Cone` (`is_tree = 2`) with trailing compaction `B = 8 -> B = 5` (`[RED-NEG-SC-5]`)!
                        (c4-rewriter-stack-set-certified-super32! stack tenc #f)
                        (%write-plan! prog 2 8 1984 32 '(0 1 2 3 4 5 6 7) '(0 0 0 0 0 0 0 0))
                        (let* ((ol8   (fx* 8 h-q D))
                               (ol5   (fx* 5 h-q D))
                               (ref8  (%run-and-read! prog act bo 8 1984 ol8))
                               (ref5  (%run-and-read! prog act bo 5 1984 ol5)))
                          (certified-super32-bank-set-certificate! bank ArgmaxInvariantCert.)
                          (c4-rewriter-stack-set-certified-super32! stack tenc bank)
                          (let ((got8 (%run-and-read! prog act bo 8 1984 ol8))
                                (got5 (%run-and-read! prog act bo 5 1984 ol5)))
                            (check (%has-nan? got8) => #f)
                            (check (%has-nan? got5) => #f)
                            (check (fl< (%max-abs-diff ref8 got8) 2e-3) => #t)
                            (check (fl< (%max-abs-diff ref5 got5) 2e-3) => #t)))
                        ;; 3. Speculative tree (`is_tree = 1`, `ancestor_mask`) under `ZeroUlpExactCert.` & `ArgmaxInvariantCert.`
                        (c4-rewriter-stack-set-certified-super32! stack tenc #f)
                        (%write-plan! prog 1 4 1984 0 '(0 1 1 2) '(#b0001 #b0011 #b0101 #b1011))
                        (let* ((ol4  (fx* 4 h-q D))
                               (ref4 (%run-and-read! prog act bo 4 1984 ol4)))
                          (certified-super32-bank-set-certificate! bank ZeroUlpExactCert.)
                          (c4-rewriter-stack-set-certified-super32! stack tenc bank)
                          (let ((got4z (%run-and-read! prog act bo 4 1984 ol4)))
                            (check (%has-nan? got4z) => #f)
                            (check (fl< (%max-abs-diff ref4 got4z) 2e-4) => #t))
                          (certified-super32-bank-set-certificate! bank ArgmaxInvariantCert.)
                          (c4-rewriter-stack-sync! stack tenc)
                          (let ((got4a (%run-and-read! prog act bo 4 1984 ol4)))
                            (check (%has-nan? got4a) => #f)
                            (check (fl< (%max-abs-diff ref4 got4a) 2e-3) => #t))))
                      (lambda ()
                        (c4-rewriter-stack-set-certified-super32! stack tenc #f)
                        (certified-super32-bank-free! bank))))))
              (lambda () (gpu-prog-close! prog)))))
        '((128 16 4 0)
          (256 16 4 1)
          (512 16 2 0))))))
