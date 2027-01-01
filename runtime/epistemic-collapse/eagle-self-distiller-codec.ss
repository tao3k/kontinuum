;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme EAGLE-3 Distiller Initializers, KEG3 Quantizer/Exporter &
;;; Target-Layer Seeder (`runtime/epistemic-collapse/eagle-self-distiller-codec.ss`).
;;;
;;; Extracted from `eagle-self-distiller.ss` to maintain clean Vyzo `26.02`
;;; modularity while keeping all `defstruct` definitions and `100%` export &
;;; `.o1` struct ABI parity intact on the facade.

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le f32->u8v-le pack-gpu-dispatch-256b!)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        "eagle-keg3-codec.ss"
        "eagle-tree-draft-engine.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-write-file-u8vector))

(export
  %eagle-init-uniform-f32!
  %eagle-init-fc-residual-prior!
  %eagle-quantize-f32-gpu-matrix!
  %eagle-copy-f32-gpu-vec!
  %eagle-export-keg3-buffers!
  %eagle-seed-target-ffn-buffers!
  %eagle-harvest-flat-rows!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum (fxquotient (fx+ a (fx- b 1)) b))
(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%h-w   (wid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-weight+ wid))
(def (%u32-le (n : :fixnum)) => :u8vector (u32s->u8v-le (list n)))

(def (%pack-tg! tape ci pso gx gy bx bufs imms)
  (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ pso gx gy 1 bx 1 1 bufs imms))

(def (%submit-wait! prog tape cnt)
  (when (fx> cnt 0)
    (let ((tk (gpu-prog-submit-tape! prog tape cnt)))
      (gpu-prog-wait-ticket! prog tk)
      (gpu-prog-release-tickets! prog))))

;; Deterministic pure-Scheme LCG pseudo-random initializer (reproducible, zero FFI).
(def (%eagle-init-uniform-f32! (v : :f32vector) (scale : :flonum) (seed : :fixnum)) => :fixnum
  (let ((n (f32vector-length v)) (st seed))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) st)
      (set! st (fxand (fx+ (fx* st 1664525) 1013904223) #x7FFFFFFF))
      (f32vector-set! v i (fl* (fl- (fl/ (exact->inexact st) 1073741824.0) 1.0) scale)))))

(def (%eagle-init-fc-residual-prior! (H : :fixnum) (noise : :flonum) (seed : :fixnum)) => :f32vector
  (let* ((cols (fx* 3 H)) (v (make-f32vector (fx* H cols) 0.0)))
    (%eagle-init-uniform-f32! v noise seed)
    (do ((i 0 (fx+ i 1))) ((fx>= i H) v)
      (let ((r (fx* i cols)))
        (f32vector-set! v (fx+ r i)                 (fl+ (f32vector-ref v (fx+ r i))                 0.15))
        (f32vector-set! v (fx+ r (fx+ H i))         (fl+ (f32vector-ref v (fx+ r (fx+ H i)))         0.25))
        (f32vector-set! v (fx+ r (fx+ (fx* 2 H) i)) (fl+ (f32vector-ref v (fx+ r (fx+ (fx* 2 H) i))) 0.60))))))

(def (%wr-u16! (u : :u8vector) (off : :fixnum) (v : :fixnum)) => :void
  (u8vector-set! u off (fxand v #xFF))
  (u8vector-set! u (fx+ off 1) (fxand (fxarithmetic-shift-right v 8) #xFF))
  (void))

(def (%wr-u32! (u : :u8vector) (off : :fixnum) (v : :fixnum)) => :void
  (u8vector-set! u off          (fxand v #xFF))
  (u8vector-set! u (fx+ off 1)  (fxand (fxarithmetic-shift-right v 8) #xFF))
  (u8vector-set! u (fx+ off 2)  (fxand (fxarithmetic-shift-right v 16) #xFF))
  (u8vector-set! u (fx+ off 3)  (fxand (fxarithmetic-shift-right v 24) #xFF))
  (void))

(def (%eagle-quantize-f32-gpu-matrix! prog (bid : :fixnum) (rows : :fixnum) (cols : :fixnum)
                                      (qtype : :fixnum) (dst : :u8vector) (dst-off : :fixnum)) => :fixnum
  (let* ((nelem (* rows cols)) (fv (make-f32vector nelem 0.0))
         (nb (fxquotient cols 32)) (q4? (fx= qtype +eagle-dt-q4-0+)) (cur dst-off))
    (gpu-prog-read-f32! prog bid 0 fv nelem)
    (do ((r 0 (fx+ r 1))) ((fx>= r rows) cur)
      (let ((rb (* r cols)))
        (do ((b 0 (fx+ b 1))) ((fx>= b nb))
          (let ((k0 (fx+ rb (fx* b 32))) (amax 0.0))
            (do ((j 0 (fx+ j 1))) ((fx>= j 32))
              (let* ((v (f32vector-ref fv (fx+ k0 j))) (av (if (fl< v 0.0) (fl- 0.0 v) v)))
                (when (fl> av amax) (set! amax av))))
            (let* ((d-raw (if (fl> amax 0.0) (fl/ amax (if q4? 7.5 127.0)) 0.0))
                   (d-u16 (ieee754-flonum->f16-u16 d-raw)) (d-f (ieee754-f16-u16->flonum d-u16))
                   (inv-d (if (fl> d-f 0.0) (fl/ 1.0 d-f) 0.0)))
              (%wr-u16! dst cur d-u16)
              (if q4?
                (begin
                  (do ((j 0 (fx+ j 1))) ((fx>= j 16))
                    (let* ((q0 (fxmax 0 (fxmin 15 (fx+ 8 (inexact->exact (flround (fl* (f32vector-ref fv (fx+ k0 j)) inv-d)))))))
                           (q1 (fxmax 0 (fxmin 15 (fx+ 8 (inexact->exact (flround (fl* (f32vector-ref fv (fx+ k0 (fx+ j 16))) inv-d))))))))
                      (u8vector-set! dst (fx+ cur (fx+ 2 j)) (fxior q0 (fxarithmetic-shift-left q1 4)))))
                  (set! cur (fx+ cur 18)))
                (begin
                  (do ((j 0 (fx+ j 1))) ((fx>= j 32))
                    (let ((q (fxmax -127 (fxmin 127 (inexact->exact (flround (fl* (f32vector-ref fv (fx+ k0 j)) inv-d)))))))
                      (u8vector-set! dst (fx+ cur (fx+ 2 j)) (fxand q #xFF))))
                  (set! cur (fx+ cur 34)))))))))))

(def (%eagle-copy-f32-gpu-vec! prog (bid : :fixnum) (H : :fixnum) (dst : :u8vector) (dst-off : :fixnum)) => :fixnum
  (let ((fv (make-f32vector H 0.0)))
    (gpu-prog-read-f32! prog bid 0 fv H)
    (do ((i 0 (fx+ i 1))) ((fx>= i H) (+ dst-off (* H 4)))
      (let ((b (f32->u8v-le (f32vector-ref fv i))))
        (subu8vector-move! b 0 4 dst (+ dst-off (* i 4)))))))

(def (%eagle-export-keg3-buffers!
       prog (H : :fixnum) (I-d : :fixnum) (n-q : :fixnum) (n-kv : :fixnum) (hd : :fixnum)
       (qkv-dim : :fixnum) (q-dim : :fixnum) (rope-u32 : :fixnum) (eps-u32 : :fixnum)
       (b-fc : :fixnum) (b-qkv : :fixnum) (b-o : :fixnum) (b-nffn : :fixnum)
       (b-gate : :fixnum) (b-up : :fixnum) (b-down : :fixnum) (b-nout : :fixnum)
       (qtype : :fixnum) (ftbl : :u32vector) (out-path : :t))
  (let* ((flags +eagle-flag-direct-2h-qkv+)
         (fcnt  (fxmin +eagle-frspec-freq-cap+ (u32vector-length ftbl)))
         (wsz   (eagle-keg3-payload-bytes H I-d qtype n-q n-kv hd flags))
         (kvsz  (eagle-draft-kv-bytes n-kv hd))
         (tot   (eagle-keg3-file-bytes H I-d qtype n-q n-kv hd fcnt flags)))
    (if (or (fx<= wsz 0) (fx<= tot 0) (not (eagle-budget-admissible? wsz (+ kvsz 2621440))))
      #f
      (let ((out (make-u8vector tot 0)))
        (%wr-u32! out 0  +eagle-keg3-magic+) (%wr-u32! out 4  1)
        (%wr-u32! out 8  H)                  (%wr-u32! out 12 I-d)
        (%wr-u32! out 16 qtype)              (%wr-u32! out 20 n-q)
        (%wr-u32! out 24 n-kv)               (%wr-u32! out 28 hd)
        (%wr-u32! out 32 rope-u32)           (%wr-u32! out 36 fcnt)
        (%wr-u32! out 40 eps-u32)            (%wr-u32! out 44 flags)
        (let* ((p +eagle-keg3-header-bytes+)
               (p (%eagle-quantize-f32-gpu-matrix! prog b-fc   H       (* 3 H) qtype out p))
               (p (%eagle-quantize-f32-gpu-matrix! prog b-qkv  qkv-dim (* 2 H) qtype out p))
               (p (%eagle-quantize-f32-gpu-matrix! prog b-o    H       q-dim   qtype out p))
               (p (%eagle-copy-f32-gpu-vec!        prog b-nffn H               out p))
               (p (%eagle-quantize-f32-gpu-matrix! prog b-gate I-d     H       qtype out p))
               (p (%eagle-quantize-f32-gpu-matrix! prog b-up   I-d     H       qtype out p))
               (p (%eagle-quantize-f32-gpu-matrix! prog b-down H       I-d     qtype out p))
               (p (%eagle-copy-f32-gpu-vec!        prog b-nout H               out p)))
          (do ((i 0 (fx+ i 1))) ((fx>= i fcnt))
            (%wr-u32! out (+ p (* i 4)) (u32vector-ref ftbl i)))
          (and (eagle-keg3-parse-header out H)
               (begin (when (string? out-path) (host-storage-write-file-u8vector out-path out)) out)))))))

;; Seed `b-nffn`, `b-gate`, `b-up`, `b-down` from Target Layer `L-1`'s pretrained
;; SwiGLU FFN (top-`I_d` highest-L2-energy `w_down` columns, `< 80 ms`, 0 permanent RAM).
(def (%eagle-seed-target-ffn-buffers!
       prog (tape : :u8vector) (pso-gather : :fixnum)
       (H : :fixnum) (I-d : :fixnum)
       (b-nffn : :fixnum) (b-gate : :fixnum) (b-up : :fixnum) (b-down : :fixnum)
       (scale-down : :flonum)) => :boolean
  (let* ((nops (gpu-prog-op-count prog))
         (v (make-u32vector 40 0)) (v0 (make-u32vector 40 0)) (v2 (make-u32vector 40 0)))
    (let lp ((i (fx- nops 2)))
      (cond
        ((fx< i 1) #f)
        (else
         (gpu-prog-read-op prog i v)
         (if (and (fx= (u32vector-ref v 0) +mg-op-glu-linear+)
                  (fx= (u32vector-ref v 26) H) (fx>= (u32vector-ref v 25) I-d))
           (let* ((I-tgt (u32vector-ref v 25)) (wg (u32vector-ref v 9))
                  (wu (u32vector-ref v 10)) (g-dt (u32vector-ref v 17)))
             (gpu-prog-read-op prog (fx- i 1) v0)
             (gpu-prog-read-op prog (fx+ i 1) v2)
             (if (not (and (fx= (u32vector-ref v2 0) +mg-op-linear+)
                           (fx= (u32vector-ref v2 25) H) (fx= (u32vector-ref v2 26) I-tgt)))
               (lp (fx- i 1))
               (let* ((wd-id (u32vector-ref v2 9)) (wd-dt (u32vector-ref v2 17))
                      (wn-id (and (fx= (u32vector-ref v0 0) 1) (u32vector-ref v0 9)))
                      (wn-dt (and wn-id (u32vector-ref v0 17)))
                      (blk 256) (b-ids (gpu-prog-alloc-raw-buf! prog (* (fxmax blk I-d) 4) 0))
                      (b-tmp (gpu-prog-alloc-raw-buf! prog (* blk I-tgt 4) 0))
                      (row-f (make-f32vector (* blk I-tgt) 0.0))
                      (e2 (make-f64vector I-tgt 0.0)) (idv (make-u32vector blk 0))
                      (gather-wd! (lambda (r0 rm)
                                    (do ((r 0 (fx+ r 1))) ((fx>= r rm)) (u32vector-set! idv r (fx+ r0 r)))
                                    (gpu-prog-write-u32! prog b-ids 0 idv rm)
                                    (%pack-tg! tape 0 pso-gather (%cdiv I-tgt 256) rm 256
                                      `((0 ,(%h-w wd-id)) (1 ,(%h-dev b-ids)) (2 ,(%h-dev b-tmp)))
                                      `((3 ,(%u32-le rm)) (4 ,(%u32-le I-tgt)) (5 ,(%u32-le wd-dt))))
                                    (%submit-wait! prog tape 1)
                                    (gpu-prog-read-f32! prog b-tmp 0 row-f (* rm I-tgt)))))
                 (when (and wn-id (fx>= wn-id 0) (fx< wn-id #x80000000))
                   (gpu-prog-write-u32! prog b-ids 0 (u32vector 0) 1)
                   (%pack-tg! tape 0 pso-gather (%cdiv H 256) 1 256
                     `((0 ,(%h-w wn-id)) (1 ,(%h-dev b-ids)) (2 ,(%h-dev b-nffn)))
                     `((3 ,(%u32-le 1)) (4 ,(%u32-le H)) (5 ,(%u32-le wn-dt))))
                   (%submit-wait! prog tape 1))
                 (do ((r0 0 (fx+ r0 blk))) ((fx>= r0 H))
                   (let ((rm (fxmin blk (fx- H r0))))
                     (gather-wd! r0 rm)
                     (do ((r 0 (fx+ r 1))) ((fx>= r rm))
                       (let ((base (* r I-tgt)))
                         (do ((j 0 (fx+ j 1))) ((fx>= j I-tgt))
                           (let ((val (f32vector-ref row-f (+ base j))))
                             (f64vector-set! e2 j (fl+ (f64vector-ref e2 j) (fl* val val)))))))))
                 (let* ((pairs (let lp2 ((j 0) (acc '()))
                                 (if (fx>= j I-tgt) acc (lp2 (fx+ j 1) (cons (cons j (f64vector-ref e2 j)) acc)))))
                        (top (list-sort (lambda (a b) (fl> (cdr a) (cdr b))) pairs))
                        (sel (make-u32vector I-d 0)) (wd-sub (make-f32vector (* H I-d) 0.0)))
                   (let lp3 ((xs top) (k 0))
                     (when (and (pair? xs) (fx< k I-d)) (u32vector-set! sel k (caar xs)) (lp3 (cdr xs) (fx+ k 1))))
                   (do ((r0 0 (fx+ r0 blk))) ((fx>= r0 H))
                     (let ((rm (fxmin blk (fx- H r0))))
                       (gather-wd! r0 rm)
                       (do ((r 0 (fx+ r 1))) ((fx>= r rm))
                         (let ((sb (* r I-tgt)) (db (* (+ r0 r) I-d)))
                           (do ((k 0 (fx+ k 1))) ((fx>= k I-d))
                             (f32vector-set! wd-sub (+ db k)
                               (fl* scale-down (f32vector-ref row-f (+ sb (u32vector-ref sel k))))))))))
                   (gpu-prog-write-f32! prog b-down 0 wd-sub (* H I-d))
                   (gpu-prog-write-u32! prog b-ids 0 sel I-d)
                   (%pack-tg! tape 0 pso-gather (%cdiv H 256) I-d 256
                     `((0 ,(%h-w wg)) (1 ,(%h-dev b-ids)) (2 ,(%h-dev b-gate)))
                     `((3 ,(%u32-le I-d)) (4 ,(%u32-le H)) (5 ,(%u32-le g-dt))))
                   (%pack-tg! tape 1 pso-gather (%cdiv H 256) I-d 256
                     `((0 ,(%h-w wu)) (1 ,(%h-dev b-ids)) (2 ,(%h-dev b-up)))
                     `((3 ,(%u32-le I-d)) (4 ,(%u32-le H)) (5 ,(%u32-le g-dt))))
                   (%submit-wait! prog tape 2)
                   (gpu-prog-free-buf! prog b-tmp) (gpu-prog-free-buf! prog b-ids) #t))))
           (lp (fx- i 1))))))))

;; Exact flat `0..nops` hidden-tap harvester helper returning chunks built by `mk-chunk-fn`.
(def (%eagle-harvest-flat-rows! prog tenc (eng : eagle-tree-draft-engine)
                                tok-ids-list reset-fn! prefill-fn!
                                (max-chunks : :fixnum) (T : :fixnum) (stride : :fixnum)
                                mk-chunk-fn) => :list
  (let* ((nops (gpu-prog-op-count prog))
         (H    (eagle-hidden-taps-hidden-dim (eagle-tree-draft-engine-taps eng)))
         (vec  (if (vector? tok-ids-list) tok-ids-list (list->vector tok-ids-list)))
         (n    (vector-length vec)) (cout (make-s32vector T -1)) (st4 (make-u32vector 4 0))
         (stream? (fx= stride T)) (out '()))
    (gpu-prog-ensure-batch-capacity! prog T)
    (when stream? (reset-fn!))
    (let lp ((off 0) (cnt 0))
      (if (or (fx>= cnt max-chunks) (fx> (fx+ off T) n)) (reverse out)
        (begin
          (unless stream?
            (reset-fn!)
            (when (fx> off 0)
              (let ((pre (make-s32vector off 0)))
                (do ((j 0 (fx+ j 1))) ((fx>= j off)) (s32vector-set! pre j (vector-ref vec j)))
                (prefill-fn! pre off))))
          (let ((s32 (make-s32vector T 0)) (u32 (make-u32vector T 0)))
            (do ((j 0 (fx+ j 1))) ((fx>= j T))
              (let ((id (vector-ref vec (fx+ off j)))) (s32vector-set! s32 j id) (u32vector-set! u32 j id)))
            (gpu-prog-begin-wave! prog s32 T 0 #f)
            (let ((tk (graph-tape-submit-range! tenc 0 nops T off 0 0)))
              (gpu-prog-wait-ticket! prog tk) (gpu-prog-release-tickets! prog))
            (gpu-prog-end-wave! prog T 0 1 cout st4)
            (let-values (((h-lo h-mid h-hi lm-in) (eagle-engine-read-tap-rows! eng T)))
              (set! out (cons (mk-chunk-fn T H u32 h-lo h-mid h-hi lm-in) out))))
          (let ((nxt (fx+ off stride)))
            (lp (if (and (not stream?) (fx> (fx+ nxt T) n) (fx< (fx+ off T) n)) (fx- n T) nxt)
                (fx+ cnt 1))))))))
