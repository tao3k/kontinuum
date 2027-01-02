;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Admission Predicates, Arena Struct, & Static O(N) Fusion Plan
;;; for K-Major `Q4_0_GPU` Weight Arena (`runtime/wavefront/gpu-weight-arena-plan.ss`).
;;;
;;; Strictly ZERO C/FFI, ZERO raw mutexes.

(import "device-program.ss"
        "unified-wave-compiler.ss"
        "persistent-megakernel-matcher.ss")

(export
  +q4gpu-wire-dtype+
  +q4gpu-tile-bytes+
  +q4gpu-auto-max-dense-bytes+
  +q4gpu-moe-inram-max-pack-mib+
  (struct-out q4gpu-weight-arena)
  q4gpu-arena-estimate-bytes
  q4gpu-arena-admissible-dense?
  q4gpu-arena-moe-inram-admissible?
  q4gpu-arena-moe-inram-headroom-admissible?
  q4gpu-multi3-alias-safe?
  q4gpu-encode-post-rmsnorm-ctrl
  q4gpu-splitk-post-rmsnorm-admissible?
  q4gpu-splitk-post-rmsnorm-splits
  q4gpu-rmsnorm-glu-fused-admissible?
  %q4gpu-cdiv
  %q4gpu-valid-w?
  %q4gpu-build-fusion-plan)

(def +q4gpu-wire-dtype+ 2)
(def +q4gpu-tile-bytes+ 1152)
(def +f32-one-bits+     #x3F800000)
(def +q4gpu-auto-max-dense-bytes+ (* 4608 1048576))
(def +q4gpu-moe-inram-max-pack-mib+ 2048)

(def (%q4gpu-cdiv (a : :fixnum) (b : :fixnum)) => :fixnum
  (fxquotient (fx+ a (fx- b 1)) b))
(def (%q4gpu-valid-w? (wid : :fixnum)) => :boolean (and (fx>= wid 0) (fx< wid #x80000000)))

(def (q4gpu-arena-estimate-bytes prog) => :integer
  (let ((nops (gpu-prog-op-count prog))
        (v    (make-u32vector 40 0))
        (seen (make-hash-table-eqv))
        (tot  0))
    (do ((i 0 (fx+ i 1))) ((fx>= i nops))
      (gpu-prog-read-op prog i v)
      (let ((k (u32vector-ref v 0)) (dt (u32vector-ref v 17)))
        (when (and (fx= dt +q4gpu-wire-dtype+)
                   (or (fx= k +mg-op-linear+) (fx= k +mg-op-glu-linear+) (fx= k +mg-op-lm-head-argmax+)))
          (let ((N (u32vector-ref v 25)) (K (u32vector-ref v 26)))
            (when (and (fx> N 0) (fx> K 0) (fx= (fxmodulo K 64) 0))
              (let ((add! (lambda (wid)
                            (when (and (%q4gpu-valid-w? wid) (not (hash-get seen wid)))
                              (hash-put! seen wid #t)
                              (set! tot (+ tot (* (%q4gpu-cdiv N 32) (fxquotient K 64) +q4gpu-tile-bytes+)))))))
                (add! (u32vector-ref v 9))
                (when (fx= k +mg-op-glu-linear+) (add! (u32vector-ref v 10)))))))))
    (:- tot :integer)))

(def (q4gpu-arena-admissible-dense? prog (max-bytes : :fixnum := +q4gpu-auto-max-dense-bytes+)) => :boolean
  (let ((tot (q4gpu-arena-estimate-bytes prog)))
    (and (> tot 0) (<= tot max-bytes))))

(def (q4gpu-arena-moe-inram-admissible?
       (has-moe? : :boolean)
       (inram-strided? : :boolean)
       (arena-attached? : :boolean)
       (allow-sync-pack? : :boolean)
       (active-turns : :fixnum)
       (avail-ram-mb : :fixnum)
       (est-pack-mb : :fixnum)
       (floor-ram-mb : :fixnum := 4096)
       (swap-used-mb : :fixnum := 0)
       (pressure-level : :fixnum := 0)
       (max-idle-swap-mb : :fixnum := 12288)
       (max-moe-pack-mb : :fixnum := +q4gpu-moe-inram-max-pack-mib+)) => :boolean
  (let ((flr (fxmax 2048 (fxmin 8192 floor-ram-mb)))
        (swm (fxmax 4096 (fxmin 16384 max-idle-swap-mb))))
    (and has-moe?
         inram-strided?
         (not arena-attached?)
         allow-sync-pack?
         (fx= active-turns 0)
         (fx> est-pack-mb 0)
         (fx<= est-pack-mb max-moe-pack-mb)
         (fx= pressure-level 0)
         (fx>= avail-ram-mb (fx+ est-pack-mb flr))
         (fx< swap-used-mb swm))))

(def (q4gpu-arena-moe-inram-headroom-admissible?
       (has-moe? : :boolean)
       (inram-strided? : :boolean)
       (arena-attached? : :boolean)
       (allow-sync-pack? : :boolean)
       (active-turns : :fixnum)
       (avail-ram-mb : :fixnum)
       (est-pack-mb : :fixnum)
       (floor-ram-mb : :fixnum := 4096)
       (swap-used-mb : :fixnum := 0)
       (pressure-level : :fixnum := 0)
       (max-idle-swap-mb : :fixnum := 12288)
       (max-moe-pack-mb : :fixnum := +q4gpu-moe-inram-max-pack-mib+)) => :boolean
  (let* ((flr (fxmax 2048 (fxmin 8192 floor-ram-mb)))
         (swm (fxmax 4096 (fxmin 16384 max-idle-swap-mb)))
         (base-ok?
           (and has-moe?
                inram-strided?
                (not arena-attached?)
                allow-sync-pack?
                (fx= active-turns 0)
                (fx> est-pack-mb 0)
                (fx<= est-pack-mb max-moe-pack-mb)
                (fx= pressure-level 0)
                (fx>= avail-ram-mb (fx+ est-pack-mb flr))))
         (swap-ok?
           (or (fx< swap-used-mb swm)
               (and (fx>= avail-ram-mb (fx+ est-pack-mb (fx* 2 flr)))
                    (fx< swap-used-mb (fx* 2 swm))))))
    (and base-ok? swap-ok?)))

(def (q4gpu-multi3-alias-safe?
       (x-in : :fixnum) (y0 : :fixnum) (y1 : :fixnum) (y2 : :fixnum) (is-3way? : :boolean)) => :boolean
  (and (not (fx= y0 x-in)) (not (fx= y1 x-in)) (not (fx= y0 y1))
       (or (not is-3way?)
           (and (not (fx= y2 x-in)) (not (fx= y2 y0)) (not (fx= y2 y1))))))

(def (q4gpu-encode-post-rmsnorm-ctrl (add-y? : :boolean) (has-w? : :boolean)) => :fixnum
  (fx+ (if add-y? 1 0) (if has-w? 2 0)))

(def (q4gpu-splitk-post-rmsnorm-admissible?
       (reg? : :boolean) (B : :fixnum) (N : :fixnum) (K : :fixnum)
       (tmp-dead? : :boolean) (x-in : :fixnum) (tmp-buf : :fixnum) (dst-buf : :fixnum)) => :boolean
  (let* ((b-cls (if (and (fx>= B 1) (fx<= B +uwc-max-hardware-batch+)) (dyadic-batch-class B) B))
         (gx64  (%q4gpu-cdiv N 64))
         (nk64  (fxarithmetic-shift-right K 6)))
    (and reg? (fx>= B 3) (fx<= B 16)
         (fx> N 0) (fx<= N 4096) (fx= (fxand N 3) 0)
         (fx<= gx64 48) (fx>= nk64 32)
         (fx<= (fx* (fx* (fx* 4 b-cls) N) 4) 1048576)
         tmp-dead? (not (fx= tmp-buf x-in)) (not (fx= tmp-buf dst-buf)))))

(def (q4gpu-splitk-post-rmsnorm-splits (N : :fixnum) (K : :fixnum) (B : :fixnum)) => :fixnum
  (let ((nk64 (fxarithmetic-shift-right K 6)))
    (if (and (fx>= B 3) (fx<= B 16) (fx> N 0) (fx<= N 4096) (fx= (fxand N 3) 0)
             (fx>= K 2048) (fx= (fxand K 63) 0) (fx<= (%q4gpu-cdiv N 64) 48))
      (if (fx<= B 4) (if (fx>= nk64 64) 2 4) (if (fx< nk64 48) 2 4))
      0)))

(def (q4gpu-rmsnorm-glu-fused-admissible?
       (B : :fixnum) (N : :fixnum) (reg? : :boolean) (reg128-m1? : :boolean)) => :boolean
  (cond
    ((fx= B 1) (and reg? (fx> N 0) (fx<= N 16384)))
    ((and (fx>= B 3) (fx<= B 4)) (and (not reg128-m1?) (fx<= N 4096)))
    ((and (fx>= B 5) (fx<= B 64)) (fx< (%q4gpu-cdiv N 32) 48))
    (else #f)))

(defstruct q4gpu-weight-arena
  (prog
   wmap
   (n-tensors         : :fixnum)
   (pack-bytes        : :fixnum)
   (pack-ms           : :flonum)
   (p-rlin-m1         : :fixnum) (p-rlin-dk-m1      : :fixnum) (p-rlin-m2         : :fixnum) (p-rlin-m4         : :fixnum)
   (p-lin-m8          : :fixnum) (p-lin-m16         : :fixnum)
   (p-dual-m8         : :fixnum) (p-dual-m16        : :fixnum)
   (p-multi3-m8       : :fixnum) (p-multi3-m16      : :fixnum) (p-rmulti3-dk-m1   : :fixnum)
   (p-wks-multi3-m8   : :fixnum) (p-wks-multi3-m8-f16 : :fixnum)
   (p-wks-glu-m8      : :fixnum) (p-wks-glu-m8-f16  : :fixnum)
   (p-wks-sk-m8-f16   : :fixnum)
   (p-multi3-m16-f16  : :fixnum) (p-lin-m16-f16     : :fixnum)
   (p-sk-m16-f16      : :fixnum) (p-glu-m16-f16     : :fixnum)
   (p-sk-m8           : :fixnum) (p-sk-m16          : :fixnum) (p-sk-red          : :fixnum) (p-sk-post-rmsn    : :fixnum)
   (sk-buf            : :fixnum)
   (p-rglu-m1         : :fixnum) (p-rglu-m2         : :fixnum) (p-rglu-m4         : :fixnum)
   (p-glu-m8          : :fixnum) (p-glu-m16         : :fixnum)
   (p-rms-glu-m1      : :fixnum) (p-rms-glu-m8      : :fixnum) (p-rms-glu-m16     : :fixnum)
   (p-rlm-m1          : :fixnum) (p-rlm-m4          : :fixnum) (p-lm-m8           : :fixnum) (p-lm-m16          : :fixnum)
   (p-argmax-red      : :fixnum) (p-f32-dual        : :fixnum)
   (fusion-plan       : :vector)
   (fused-rms-glu-n   : :fixnum)
   (fused-add-n       : :fixnum)
   (fused-q4cat-n     : :fixnum)
   (fused-f32cat-n    : :fixnum)
   (fused-q4m3-n      : :fixnum)
   (fused-post-rmsn-n : :fixnum)
   (revision          : :fixnum))
  transparent: #t
  final: #t)

(def (%q4gpu-build-fusion-plan prog wmap)
  (let* ((nops (gpu-prog-op-count prog))
         (ops  (make-vector nops #f))
         (plan (make-vector nops #f))
         (read-op (lambda (j) (vector-ref ops j)))
         (n-rglu 0) (n-add 0) (n-q4c 0) (n-f32c 0) (n-q4m3 0) (n-prmsn 0))
    (do ((i 0 (fx+ i 1))) ((fx>= i nops))
      (let ((v (make-u32vector 40 0)))
        (gpu-prog-read-op prog i v)
        (vector-set! ops i v)))
    (let* ((mult-1? (lambda (o) (let ((m (u32vector-ref o 28))) (or (fx= m 0) (fx= m 1)))))
           (pcat?   (lambda (oc oa ob)
                      (and (fx= (u32vector-ref oc 0) 22)
                           (fx= (u32vector-ref oc 27) 2)
                           (fx= (u32vector-ref oc 1) (u32vector-ref oa 2))
                           (fx= (u32vector-ref oc 2) (u32vector-ref ob 2))
                           (fx= (u32vector-ref oc 25) (u32vector-ref oa 25))
                           (fx= (u32vector-ref oc 26) (u32vector-ref ob 25)))))
           (q4lin?  (lambda (o)
                      (and (fx= (u32vector-ref o 0) +mg-op-linear+)
                           (fx= (u32vector-ref o 17) +q4gpu-wire-dtype+)
                           (fx= (u32vector-ref o 27) 0) (mult-1? o)
                           (hash-get wmap (u32vector-ref o 9)))))
           (try-2!  (lambda (i o0 o1)
                      (let ((b0 (hash-get wmap (u32vector-ref o0 9))))
                        (cond
                          ((not (and (fx= (u32vector-ref o0 17) +q4gpu-wire-dtype+) b0)) 0)
                          ((and (q4lin? o1)
                                (fx= (u32vector-ref o1 1) (u32vector-ref o0 1))
                                (fx= (u32vector-ref o1 26) (u32vector-ref o0 26))
                                (q4gpu-multi3-alias-safe?
                                  (u32vector-ref o0 1) (u32vector-ref o0 2)
                                  (u32vector-ref o1 2) -1 #f))
                           (vector-set! plan i
                             (vector 'q4-multi2 b0 (hash-get wmap (u32vector-ref o1 9))
                                     (u32vector-ref o0 1) (u32vector-ref o0 2) (u32vector-ref o1 2)
                                     (u32vector-ref o0 25) (u32vector-ref o1 25) (u32vector-ref o0 26)))
                           (set! n-q4m3 (fx+ n-q4m3 1)) 2)
                          ((and (fx= (u32vector-ref o1 0) 21)
                                (fx= (u32vector-ref o1 2) (u32vector-ref o0 2))
                                (fx= (u32vector-ref o1 25) (u32vector-ref o0 25))
                                (fx= (u32vector-ref o1 33) +f32-one-bits+)
                                (pvm-scratch-buf-dead-after? read-op (u32vector-ref o0 2) (fx+ i 2) nops))
                           (vector-set! plan i
                             (vector 'lin-add b0 (u32vector-ref o0 1) (u32vector-ref o1 1)
                                     (u32vector-ref o0 25) (u32vector-ref o0 26)))
                           (set! n-add (fx+ n-add 1)) 2)
                          ((and (or (fx= (u32vector-ref o1 0) 1) (fx= (u32vector-ref o1 0) 2))
                                (fx= (u32vector-ref o1 1) (u32vector-ref o0 2))
                                (fx= (u32vector-ref o1 25) (u32vector-ref o0 25))
                                (fx<= (u32vector-ref o0 25) 4096) (fx= (fxand (u32vector-ref o0 25) 3) 0)
                                (or (fx= (u32vector-ref o1 0) 1) (%q4gpu-valid-w? (u32vector-ref o1 9)))
                                (not (fx= (u32vector-ref o0 2) (u32vector-ref o0 1)))
                                (not (fx= (u32vector-ref o0 2) (u32vector-ref o1 2)))
                                (pvm-scratch-buf-dead-after? read-op (u32vector-ref o0 2) (fx+ i 2) nops))
                           (let* ((add-y? (fx= (u32vector-ref o1 0) 2))
                                  (w1     (u32vector-ref o1 9))
                                  (has-w? (or add-y? (%q4gpu-valid-w? w1))))
                             (vector-set! plan i
                               (vector 'lin-post-rmsnorm b0 (u32vector-ref o0 1) w1 (u32vector-ref o1 2)
                                       (u32vector-ref o0 25) (u32vector-ref o0 26)
                                       (u32vector-ref o1 33) (q4gpu-encode-post-rmsnorm-ctrl add-y? has-w?)
                                       (u32vector-ref o0 2)))
                             (set! n-prmsn (fx+ n-prmsn 1)) 2))
                          (else 0))))))
      (let lp ((i 0))
        (when (fx< i nops)
          (let* ((o0  (vector-ref ops i))
                 (k0  (u32vector-ref o0 0))
                 (dt0 (u32vector-ref o0 17)))
            (cond
              ((and (fx= k0 +pvm-op-rmsnorm+) (fx< (fx+ i 1) nops)
                    (%q4gpu-valid-w? (u32vector-ref o0 9)))
               (let* ((o1     (vector-ref ops (fx+ i 1)))
                      (x-in   (u32vector-ref o0 1))
                      (x-norm (u32vector-ref o0 2))
                      (w-norm (u32vector-ref o0 9))
                      (H0     (u32vector-ref o0 25))
                      (eps0   (u32vector-ref o0 33))
                      (dst-y  (u32vector-ref o1 2))
                      (N1     (u32vector-ref o1 25))
                      (K1     (u32vector-ref o1 26))
                      (act1   (u32vector-ref o1 27))
                      (bg     (hash-get wmap (u32vector-ref o1 9)))
                      (bu     (hash-get wmap (u32vector-ref o1 10))))
                 (if (and (fx= (u32vector-ref o1 0) +mg-op-glu-linear+)
                          (fx= (u32vector-ref o1 17) +q4gpu-wire-dtype+)
                          (fx= (u32vector-ref o1 1) x-norm)
                          (not (fx= x-in x-norm))
                          (not (fx= dst-y x-in)) (not (fx= dst-y x-norm))
                          (fx> N1 0) (fx= K1 H0) (fx= (fxmodulo K1 64) 0)
                          (fixnum? bg) (fixnum? bu)
                          (pvm-scratch-buf-dead-after? read-op x-norm (fx+ i 2) nops))
                   (begin
                     (vector-set! plan i
                       (vector 'rmsnorm-glu w-norm eps0 bg bu x-in dst-y N1 K1 act1))
                     (set! n-rglu (fx+ n-rglu 1))
                     (lp (fx+ i 2)))
                   (lp (fx+ i 1)))))
              ((and (fx= k0 +mg-op-linear+) (fx= (u32vector-ref o0 27) 0) (mult-1? o0)
                    (fx< (fx+ i 2) nops))
               (let* ((o1 (vector-ref ops (fx+ i 1)))
                      (o2 (vector-ref ops (fx+ i 2)))
                      (same-in? (and (fx= (u32vector-ref o1 0) +mg-op-linear+)
                                     (fx= (u32vector-ref o1 17) dt0)
                                     (fx= (u32vector-ref o1 27) 0) (mult-1? o1)
                                     (fx= (u32vector-ref o1 1) (u32vector-ref o0 1))
                                     (fx= (u32vector-ref o1 26) (u32vector-ref o0 26))
                                     (pcat? o2 o0 o1))))
                 (cond
                   ((and same-in? (fx= dt0 +q4gpu-wire-dtype+)
                         (hash-get wmap (u32vector-ref o0 9))
                         (hash-get wmap (u32vector-ref o1 9)))
                    (vector-set! plan i
                      (vector 'q4-concat
                              (hash-get wmap (u32vector-ref o0 9))
                              (hash-get wmap (u32vector-ref o1 9))
                              (u32vector-ref o0 1) (u32vector-ref o2 3)
                              (u32vector-ref o0 25) (u32vector-ref o1 25)
                              (u32vector-ref o0 26)))
                    (set! n-q4c (fx+ n-q4c 1))
                    (lp (fx+ i 3)))
                   ((and same-in? (fx= dt0 0)
                         (fx<= (u32vector-ref o0 25) 64) (fx<= (u32vector-ref o1 25) 64)
                         (fx= (fxmodulo (u32vector-ref o0 26) 128) 0))
                    (vector-set! plan i
                      (vector 'f32-concat
                              (u32vector-ref o0 9) (u32vector-ref o1 9)
                              (u32vector-ref o0 1) (u32vector-ref o2 3)
                              (u32vector-ref o0 25) (u32vector-ref o1 25)
                              (u32vector-ref o0 26)))
                    (set! n-f32c (fx+ n-f32c 1))
                    (lp (fx+ i 3)))
                   ((and (q4lin? o0) (q4lin? o1) (q4lin? o2)
                         (fx= (u32vector-ref o1 1) (u32vector-ref o0 1))
                         (fx= (u32vector-ref o2 1) (u32vector-ref o0 1))
                         (fx= (u32vector-ref o1 26) (u32vector-ref o0 26))
                         (fx= (u32vector-ref o2 26) (u32vector-ref o0 26))
                         (q4gpu-multi3-alias-safe?
                           (u32vector-ref o0 1) (u32vector-ref o0 2)
                           (u32vector-ref o1 2) (u32vector-ref o2 2) #t))
                    (vector-set! plan i
                      (vector 'q4-multi3
                              (hash-get wmap (u32vector-ref o0 9))
                              (hash-get wmap (u32vector-ref o1 9))
                              (hash-get wmap (u32vector-ref o2 9))
                              (u32vector-ref o0 1)
                              (u32vector-ref o0 2) (u32vector-ref o1 2) (u32vector-ref o2 2)
                              (u32vector-ref o0 25) (u32vector-ref o1 25) (u32vector-ref o2 25)
                              (u32vector-ref o0 26)))
                    (set! n-q4m3 (fx+ n-q4m3 1))
                    (lp (fx+ i 3)))
                   (else (let ((adv (try-2! i o0 o1)))
                           (lp (fx+ i (if (fx> adv 0) adv 1))))))))
              ((and (fx= k0 +mg-op-linear+) (fx= dt0 +q4gpu-wire-dtype+)
                    (fx= (u32vector-ref o0 27) 0) (mult-1? o0)
                    (fx< (fx+ i 1) nops) (hash-get wmap (u32vector-ref o0 9)))
               (let ((adv (try-2! i o0 (vector-ref ops (fx+ i 1)))))
                 (lp (fx+ i (if (fx> adv 0) adv 1)))))
              (else (lp (fx+ i 1))))))))
    (values plan n-rglu n-add n-q4c n-f32c n-q4m3 n-prmsn)))
