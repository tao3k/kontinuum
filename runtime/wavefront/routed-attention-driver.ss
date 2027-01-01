;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Metal 3 Stage-1 Pyramidal Thermodynamic Routed Super32 Attention Bank
;;; & Track-Gated `graph-tape-encoder` Op-Rewriter
;;; (`runtime/wavefront/routed-attention-driver.ss`, RFC-0006 & ADR-0246).
;;;
;;; Formal Proofs: `SixLawPrefillOoppAttentionSafety.lean` (Theorems SL-2b,
;;; SL-5, SL-6, SL-8, SL-9 & `[RED-NEG-SL-4..5]`).
;;;
;;; Architectural Properties:
;;;   - Dedicated GPU library slot `+gqa-routed-super32-lib-slot+ = 3` (zero
;;;     conflict with base/batch/super32-f16/cps/pvm slots).
;;;   - Model-blind discovery across arbitrary compiled `gpu-program` FP16
;;;     Global attention layers (SWA & GDN layers strictly excluded by topology!).
;;;   - Strict Six-Law Gate (`six-law-routed-blocklist-admit?`):
;;;       * `flat-strict-zero-ulp`: ALWAYS fails closed (`0` rewrites -> exact `0-ULP`)!
;;;       * `star-causal-routed-top-m`: rewrites `+mg-op-gqa-attn+` into
;;;         `kont_gqa_routed_super32_f16_d{128,256,512}` ONLY when SWA=0, B=1,
;;;         is_tree=0, epoch & compaction epoch match, every block index is in
;;;         bounds `[0, n-blocks)`, and Maxwell observer cost < saved KV bytes!
;;;   - Explicit leak-free `routed-attn-bank-free!` (`remaining_bytes = 0`).
;;;   - Strictly ZERO C/FFI imports, ZERO raw OS mutexes, ZERO mutable globals.

(import :std/sync/concurrent
        (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le pack-gpu-dispatch-256b!
                 tape-record-set-concurrent!)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/super-block-routed-attn-ast
                 emit-gqa-routed-super32-f16-msl)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
                 +six-law-track-flat-strict-zero-ulp+
                 +six-law-track-star-causal-routed-top-m+
                 six-law-all-blocks-in-bounds?
                 six-law-routed-blocklist-admit?
                 six-law-layer-kv-bpat-bytes)
        "device-program.ss"
        "graph-dispatch-encoder.ss"
        "wavefront-dispatch-mop.ss")

(export
  +gqa-routed-super32-lib-slot+
  (struct-out routed-attn-layer-slot)
  (struct-out routed-attn-bank)
  routed-attn-bank-discover!
  routed-attn-bank-free!
  routed-attn-bank-set-track!
  routed-attn-bank-reset-silicon-stats!
  routed-attn-bank-read-silicon-stats!
  routed-attn-bank-stage-layer-route!
  routed-attn-bank-clear-routes!
  routed-attn-bank-read-layer-gqa-queries!
  routed-attn-bank-exec-layer!
  routed-attn-bank-exec-all-layers!
  routed-attn-bank-install-rewriter!
  routed-attn-bank-restore-rewriter!
  with-routed-attention-rewriter
  routed-attn-bank-stats
  SixLawRoutedAttentionBank.)

(def +gqa-routed-super32-lib-slot+ 3)

(def (%h-dev (bid : :fixnum)) => :fixnum
  (bitwise-ior +dev-buf-device+ bid))

(def (%pack-tg! tape ci pso gx gy bx bufs imms)
  (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ pso gx gy 1 bx 1 1 bufs imms))

(def (%submit-and-wait! prog tape cnt) => :boolean
  (let ((tk (gpu-prog-submit-tape! prog tape cnt)))
    (if (< tk 0)
      #f
      (let ((rc (gpu-prog-wait-ticket! prog tk)))
        (gpu-prog-release-tickets! prog)
        (= rc 0)))))

(defstruct routed-attn-layer-slot
  ((layer-idx              : :fixnum)
   (op-idx                 : :fixnum)
   (q-bid                  : :fixnum)
   (k-bid                  : :fixnum)
   (v-bid                  : :fixnum)
   (o-bid                  : :fixnum)
   (kept-bid               : :fixnum)
   (q-snap-bid             : :fixnum)
   (o-snap-bid             : :fixnum)
   (q-tap-epoch            : :fixnum)
   (h-q                    : :fixnum)
   (h-kv                   : :fixnum)
   (head-dim               : :fixnum)
   (kv-cap                 : :fixnum)
   (cap-blocks             : :fixnum)
   (swa-window             : :fixnum)
   (scale-u32              : :integer)
   (gated-q                : :fixnum)
   (kv-bytes-per-block     : :fixnum)
   ;; Staged Stage-1 route metadata
   (route-epoch            : :fixnum)
   (route-compaction-epoch : :fixnum)
   (routed-seq-len         : :fixnum)
   (routed-n-blocks        : :fixnum)
   (routed-kept-blocks     : :list)
   (routed-kept-count      : :fixnum)
   (observer-bytes         : :fixnum)
   ;; Telemetry counters
   (rewritten-waves        : :fixnum)
   (fallback-waves         : :fixnum)
   (strict-rejects         : :fixnum)
   (maxwell-rejects        : :fixnum)
   (total-full-kv-bytes    : :integer)
   (total-bpat-kv-bytes    : :integer))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#routed-attn-layer-slot)

(defstruct routed-attn-bank
  (prog
   (routing-track  : :symbol)
   (p-d128         : :fixnum)
   (p-d256         : :fixnum)
   (p-d512         : :fixnum)
   (p-generic      : :fixnum)
   (p-copy-rows    : :fixnum)
   (stats-buf-id   : :fixnum)
   (zero-u32       : :u32vector)
   (stats-u32      : :u32vector)
   (layers         : :vector)
   layers-by-op
   (freed?         : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#routed-attn-bank)

(def +routed-attn-bank-scratch+ (make-concurrent-table 16 eq? eq?-hash))

(def (%routed-get-scratch! (bank : routed-attn-bank)) => :vector
  (let ((cur (concurrent-table-ref +routed-attn-bank-scratch+ bank #f)))
    (if (vector? cur)
      cur
      (let ((v (vector (make-u8vector (fx* 8 +dev-disp-bytes+) 0)
                       (make-u32vector 256 0)
                       (make-f32vector 2048 0.0))))
        (concurrent-table-set! +routed-attn-bank-scratch+ bank v)
        v))))

(def (%routed-ensure-tape! (bank : routed-attn-bank) (nd : :fixnum)) => :u8vector
  (let* ((sc   (%routed-get-scratch! bank))
         (cur  (:- (vector-ref sc 0) :u8vector))
         (need (fx* (fxmax 1 nd) +dev-disp-bytes+)))
    (if (fx>= (u8vector-length cur) need)
      cur
      (let ((nt (make-u8vector (fxmax need (fx* 2 (u8vector-length cur))) 0)))
        (vector-set! sc 0 nt)
        nt))))

(def (%routed-ensure-kept-u32! (bank : routed-attn-bank) (klen : :fixnum)) => :u32vector
  (let* ((sc  (%routed-get-scratch! bank))
         (cur (:- (vector-ref sc 1) :u32vector)))
    (if (fx>= (u32vector-length cur) klen)
      cur
      (let ((nu (make-u32vector (fxmax klen (fx* 2 (u32vector-length cur))) 0)))
        (vector-set! sc 1 nu)
        nu))))

(def (%routed-ensure-q-f32! (bank : routed-attn-bank) (nfloats : :fixnum)) => :f32vector
  (let* ((sc  (%routed-get-scratch! bank))
         (cur (:- (vector-ref sc 2) :f32vector)))
    (if (fx>= (f32vector-length cur) nfloats)
      cur
      (let ((nf (make-f32vector (fxmax nfloats (fx* 2 (f32vector-length cur))) 0.0)))
        (vector-set! sc 2 nf)
        nf))))

(def (%select-routed-pso (b : routed-attn-bank) (head-dim : :fixnum))
  (cond
    ((fx= head-dim 128) (values b.p-d128 256))
    ((fx= head-dim 256) (values b.p-d256 256))
    ((fx= head-dim 512) (values b.p-d512 256))
    (else               (values b.p-generic 128))))

(def (%routed-layer-bufs (s : routed-attn-layer-slot) (stats-bid : :fixnum))
  `((0 ,(%h-dev s.q-bid))
    (1 ,(%h-dev s.k-bid))
    (2 ,(%h-dev s.v-bid))
    (3 ,(%h-dev s.o-bid))
    (4 ,(%h-dev s.kept-bid))
    (5 ,(%h-dev stats-bid))))

(def (%routed-layer-imms-u8 (s : routed-attn-layer-slot) (seq-len : :fixnum)
                            (n-kept : :fixnum) (total-blocks : :fixnum))
  `((6 ,(u32s->u8v-le (list (bitwise-and s.h-q #xFFFFFFFF)
                           (bitwise-and s.h-kv #xFFFFFFFF)
                           (bitwise-and seq-len #xFFFFFFFF)
                           (bitwise-and s.head-dim #xFFFFFFFF))))
    (7 ,(u32s->u8v-le (list (bitwise-and n-kept #xFFFFFFFF)
                           (bitwise-and total-blocks #xFFFFFFFF)
                           (bitwise-and s.gated-q #xFFFFFFFF)
                           (bitwise-and s.kv-cap #xFFFFFFFF))))
    (8 ,(u32s->u8v-le (list (bitwise-and s.scale-u32 #xFFFFFFFF) 0)))))

;; Model-blind discovery across all global FP16 `+mg-op-gqa-attn+` ops in `prog`.
;; SWA (`swa > 0`) and GDN layers are automatically skipped by topology!
(def (routed-attn-bank-discover!
       prog
       routing-track: (routing-track +six-law-track-flat-strict-zero-ulp+)) => routed-attn-bank
  (let* ((msl (emit-gqa-routed-super32-f16-msl))
         (rc  (gpu-prog-load-library! prog +gqa-routed-super32-lib-slot+ msl 1)))
    (when (< rc 0)
      (error "routed-attn-bank-discover!: failed to compile routed Super32 library" rc))
    (let ((p128 (gpu-prog-resolve-pso! prog +gqa-routed-super32-lib-slot+ "kont_gqa_routed_super32_f16_d128" -1 0 0 0 0))
          (p256 (gpu-prog-resolve-pso! prog +gqa-routed-super32-lib-slot+ "kont_gqa_routed_super32_f16_d256" -1 0 0 0 0))
          (p512 (gpu-prog-resolve-pso! prog +gqa-routed-super32-lib-slot+ "kont_gqa_routed_super32_f16_d512" -1 0 0 0 0))
          (pgen (gpu-prog-resolve-pso! prog +gqa-routed-super32-lib-slot+ "kont_gqa_routed_super32_f16_generic" -1 0 0 0 0))
          (pcpy (gpu-prog-resolve-pso! prog 1 "mg_oopp_copy_rows_b" -1 0 0 0 0))
          (sbid (gpu-prog-alloc-raw-buf! prog 16 0)))
      (when (or (< p128 0) (< p256 0) (< p512 0) (< pgen 0) (< sbid 0))
        (when (>= sbid 0) (gpu-prog-free-buf! prog sbid))
        (error "routed-attn-bank-discover!: failed to resolve PSOs or stats buffer"
               p128 p256 p512 pgen sbid))
      (let* ((nops (:- (gpu-prog-op-count prog) :fixnum))
             (bb   (gpu-program-buf-bytes prog))
             (meta (make-u32vector +gpu-op-meta-u32s+ 0))
             (slots-rev
               (let lp ((i 0) (lidx 0) (acc '()))
                 (if (fx>= i nops)
                   acc
                   (begin
                     (gpu-prog-read-op prog i meta)
                     (if (fx= (u32vector-ref meta 0) +mg-op-gqa-attn+)
                       (let* ((q-b    (u32vector-ref meta 1))
                              (k-b    (u32vector-ref meta 2))
                              (v-b    (u32vector-ref meta 3))
                              (o-b    (u32vector-ref meta 4))
                              (h-q    (u32vector-ref meta 25))
                              (h-kv   (u32vector-ref meta 26))
                              (d      (u32vector-ref meta 27))
                              (raw-kc (u32vector-ref meta 28))
                              (gatedq (u32vector-ref meta 29))
                              (swa    (u32vector-ref meta 30))
                              (sc32   (u32vector-ref meta 33))
                              (kbytes (if (and (vector? bb) (fx>= k-b 0) (fx< k-b (vector-length bb)))
                                        (:- (vector-ref bb k-b) :fixnum) 0))
                              (kcap   (if (fx> raw-kc 0)
                                        raw-kc
                                        (if (and (fx> h-kv 0) (fx> d 0) (fx> kbytes 0))
                                          (fxquotient kbytes (fx* h-kv d 2))
                                          0)))
                              (elems  (fx* kcap h-kv d))
                              (f16?   (and (fx> elems 0) (fx= kbytes (fx* elems 2))))
                              (cap-b  (fxmax 1 (fxquotient (fx+ kcap 31) 32)))
                              ;; Exact KV bytes per 32-token Super32 block (K+V FP16 = 2 * 2 B = 4 B/elem)
                              (kv-bpb (fx* 32 h-kv d 4)))
                         (if (and f16? (fx= swa 0) (fx> h-q 0) (fx> h-kv 0)
                                  (fx> d 0) (fx<= d 512) (fx= (fxmodulo d 32) 0)
                                  (fx= (fxmodulo h-q h-kv) 0))
                           (let* ((kbid  (gpu-prog-alloc-raw-buf! prog (fx* cap-b 4) 0))
                                  (q-el  (fx* (if (fx> gatedq 0) (fx* 2 h-q) h-q) d))
                                  (o-el  (fx* h-q d))
                                  (qsbid (gpu-prog-alloc-raw-buf! prog (fx* q-el 4) 0))
                                  (osbid (gpu-prog-alloc-raw-buf! prog (fx* o-el 4) 0)))
                             (if (or (< kbid 0) (< qsbid 0) (< osbid 0))
                               (begin
                                 (when (>= kbid 0) (gpu-prog-free-buf! prog kbid))
                                 (when (>= qsbid 0) (gpu-prog-free-buf! prog qsbid))
                                 (when (>= osbid 0) (gpu-prog-free-buf! prog osbid))
                                 (lp (fx+ i 1) lidx acc))
                               (lp (fx+ i 1) (fx+ lidx 1)
                                   (cons (make-routed-attn-layer-slot
                                           lidx i q-b k-b v-b o-b kbid qsbid osbid -1
                                           h-q h-kv d kcap cap-b swa sc32 gatedq kv-bpb
                                           -1 -1 0 0 '() 0 0
                                           0 0 0 0 0 0)
                                         acc))))
                           (lp (fx+ i 1) lidx acc)))
                       (lp (fx+ i 1) lidx acc))))))
             (slots (list->vector (reverse slots-rev)))
             (by-op (make-hash-table)))
        (do ((i 0 (fx+ i 1))) ((fx>= i (vector-length slots)))
          (let ((s (:- (vector-ref slots i) routed-attn-layer-slot)))
            (hash-put! by-op (routed-attn-layer-slot-op-idx s) s)))
        (let ((z4 (make-u32vector 4 0)))
          (gpu-prog-write-u32! prog sbid 0 z4 4)
          (make-routed-attn-bank
            prog routing-track p128 p256 p512 pgen pcpy sbid
            z4 (make-u32vector 4 0) slots by-op #f))))))

(def (routed-attn-bank-free! (bank : routed-attn-bank)) => :void
  (using (b bank :- routed-attn-bank)
    (unless b.freed?
      (set! b.freed? #t)
      (do ((i 0 (fx+ i 1))) ((fx>= i (vector-length b.layers)))
        (let ((s (vector-ref b.layers i)))
          (when (routed-attn-layer-slot? s)
            (using (sl s :- routed-attn-layer-slot)
              (when (fx>= sl.kept-bid 0)   (gpu-prog-free-buf! b.prog sl.kept-bid))
              (when (fx>= sl.q-snap-bid 0) (gpu-prog-free-buf! b.prog sl.q-snap-bid))
              (when (fx>= sl.o-snap-bid 0) (gpu-prog-free-buf! b.prog sl.o-snap-bid))))))
      (when (fx>= b.stats-buf-id 0)
        (gpu-prog-free-buf! b.prog b.stats-buf-id))
      (concurrent-table-delete! +routed-attn-bank-scratch+ bank)))
  (void))

(def (routed-attn-bank-set-track! (bank : routed-attn-bank) (track : :symbol)) => :symbol
  (set! (routed-attn-bank-routing-track bank) track)
  track)

(def (routed-attn-bank-reset-silicon-stats! (bank : routed-attn-bank)) => :void
  (using (b bank :- routed-attn-bank)
    (unless b.freed?
      (gpu-prog-write-u32! b.prog b.stats-buf-id 0 b.zero-u32 4)))
  (void))

(def (routed-attn-bank-read-silicon-stats! (bank : routed-attn-bank))
  (using (b bank :- routed-attn-bank)
    (if b.freed?
      (values 0 0)
      (begin
        (gpu-prog-read-u32! b.prog b.stats-buf-id 0 b.stats-u32 2)
        (values (u32vector-ref b.stats-u32 0)
                (u32vector-ref b.stats-u32 1))))))

(def (routed-attn-bank-clear-routes! (bank : routed-attn-bank)) => :void
  (using (b bank :- routed-attn-bank)
    (do ((i 0 (fx+ i 1))) ((fx>= i (vector-length b.layers)))
      (using (s (vector-ref b.layers i) :- routed-attn-layer-slot)
        (set! s.route-epoch -1)
        (set! s.route-compaction-epoch -1)
        (set! s.routed-seq-len 0)
        (set! s.routed-n-blocks 0)
        (set! s.routed-kept-blocks '())
        (set! s.routed-kept-count 0)
        (set! s.observer-bytes 0))))
  (void))

;; Stage a Stage-1 Pyramidal `S_1` blocklist for one global attention layer (`op-idx` or `layer-idx`).
;; Strictly validates in-bounds `[0, n-blocks)` and `length <= cap-blocks` BEFORE uploading to Metal!
(def (routed-attn-bank-stage-layer-route!
       (bank : routed-attn-bank)
       (op-idx : :fixnum)
       (seq-len : :fixnum)
       (kept-blocks : :list)
       observer-bytes: (observer-bytes : :fixnum := 0)) => :boolean
  (using (b bank :- routed-attn-bank)
    (let ((slot (hash-get b.layers-by-op op-idx)))
      (if (or b.freed? (not (routed-attn-layer-slot? slot)) (fx<= seq-len 0))
        #f
        (using (s slot :- routed-attn-layer-slot)
          (let* ((eff-seq  (fxmin seq-len s.kv-cap))
                 (n-blocks (fxquotient (fx+ eff-seq 31) 32))
                 (klen     (length kept-blocks)))
            (if (and (fx> klen 0)
                     (fx<= klen n-blocks)
                     (fx<= klen s.cap-blocks)
                     (six-law-all-blocks-in-bounds? n-blocks kept-blocks))
              (let ((u32 (%routed-ensure-kept-u32! bank klen)))
                (let lp ((xs kept-blocks) (i 0))
                  (when (pair? xs)
                    (u32vector-set! u32 i (:- (car xs) :fixnum))
                    (lp (cdr xs) (fx+ i 1))))
                (gpu-prog-write-u32! b.prog s.kept-bid 0 u32 klen)
                (set! s.route-epoch (gpu-prog-emuu-kv-write-epoch b.prog))
                (set! s.route-compaction-epoch (gpu-prog-emuu-kv-compaction-epoch b.prog))
                (set! s.routed-seq-len eff-seq)
                (set! s.routed-n-blocks n-blocks)
                (set! s.routed-kept-blocks kept-blocks)
                (set! s.routed-kept-count klen)
                (set! s.observer-bytes (fxmax 0 observer-bytes))
                #t)
              #f)))))))

;; Read ALL `G = h_q / h_kv` per-layer true live FP32 Query vectors captured by
;; the 1-CB `post-op-hook` (`q-snap-bid`) in ONE contiguous UMA read (eliminating
;; `G - 1` FFI roundtrips and shared-scratch `q-bid` aliasing!).
(def (routed-attn-bank-read-layer-gqa-queries!
       (bank : routed-attn-bank)
       (op-idx : :fixnum)
       kv-head: (kv-head : :fixnum := 0))
  (using (b bank :- routed-attn-bank)
    (let ((slot (hash-get b.layers-by-op op-idx)))
      (if (or b.freed? (not (routed-attn-layer-slot? slot)))
        #f
        (using (s slot :- routed-attn-layer-slot)
          (if (fx< s.q-tap-epoch 0)
            #f
            (let* ((d      s.head-dim)
                   (g      (fxmax 1 (fxquotient s.h-q (fxmax 1 s.h-kv))))
                   (q0     (fxmin (fx- s.h-q 1) (fx* kv-head g)))
                   (q-last (fxmin (fx- s.h-q 1) (fx+ (fx* kv-head g) (fx- g 1))))
                   (st-el  (if (fx> s.gated-q 0) (fx* 2 d) d))
                   (span-h (fx+ (fx- q-last q0) 1))
                   (span-f (fx+ (fx* (fx- span-h 1) st-el) d))
                   (flat   (%routed-ensure-q-f32! bank span-f)))
              (gpu-prog-read-f32! b.prog s.q-snap-bid (fx* q0 st-el 4) flat span-f)
              (let lp ((k (fx- g 1)) (acc '()))
                (if (fx< k 0)
                  acc
                  (let* ((qh   (fxmin (fx- s.h-q 1) (fx+ (fx* kv-head g) k)))
                         (base (fx* (fx- qh q0) st-el))
                         (qvec (make-f32vector d 0.0)))
                    (do ((j 0 (fx+ j 1))) ((fx>= j d))
                      (f32vector-set! qvec j (f32vector-ref flat (fx+ base j))))
                    (lp (fx- k 1) (cons qvec acc))))))))))))

;; Direct single-layer live Metal 3 execution helper for parity & silicon verification.
;; When `allow-full-parity?: #t` and `q-snap-bid` was captured, executes directly over
;; that layer's OWN `q-snap-bid` (0 shared-scratch aliasing!) for exact `0-ULP` verification!
(def (routed-attn-bank-exec-layer!
       (bank : routed-attn-bank)
       (layer-idx : :fixnum)
       allow-full-parity?: (allow-full? : :boolean := #f))
  (using (b bank :- routed-attn-bank)
    (if (or b.freed? (fx< layer-idx 0) (fx>= layer-idx (vector-length b.layers)))
      (values 'invalid-layer 0 0 #f)
      (using (s (vector-ref b.layers layer-idx) :- routed-attn-layer-slot)
        (let* ((cur-ep  (gpu-prog-emuu-kv-write-epoch b.prog))
               (cur-cep (gpu-prog-emuu-kv-compaction-epoch b.prog))
               (adm?    (or (and allow-full?
                                 (fx> s.routed-kept-count 0)
                                 (fx= s.routed-kept-count s.routed-n-blocks)
                                 (fx= cur-ep s.route-epoch)
                                 (fx= cur-cep s.route-compaction-epoch))
                            (six-law-routed-blocklist-admit?
                              b.routing-track s.swa-window 1 0
                              cur-ep s.route-epoch cur-cep s.route-compaction-epoch
                              s.routed-n-blocks s.routed-kept-blocks
                              s.kv-bytes-per-block s.observer-bytes))))
          (if (not adm?)
            (values 'rejected-fail-closed 0 0 #f)
            (let-values (((pso tg-sz) (%select-routed-pso b s.head-dim)))
              (let* ((tape  (%routed-ensure-tape! bank 1))
                     (q-use (if (and allow-full? (fx>= s.q-tap-epoch 0)) s.q-snap-bid s.q-bid))
                     (bufs  `((0 ,(%h-dev q-use))
                              (1 ,(%h-dev s.k-bid))
                              (2 ,(%h-dev s.v-bid))
                              (3 ,(%h-dev s.o-bid))
                              (4 ,(%h-dev s.kept-bid))
                              (5 ,(%h-dev b.stats-buf-id)))))
                (routed-attn-bank-reset-silicon-stats! b)
                (%pack-tg! tape 0 pso s.h-q 1 tg-sz bufs
                           (%routed-layer-imms-u8 s s.routed-seq-len s.routed-kept-count s.routed-n-blocks))
                (if (%submit-and-wait! b.prog tape 1)
                  (let-values (((sk ev) (routed-attn-bank-read-silicon-stats! b)))
                    (values (if allow-full? 'full-parity 'routed-super32-silicon) sk ev #t))
                  (values 'gpu-submit-failed 0 0 #f))))))))))

;; Execute ALL admitted global FP16 layers in ONE single Metal 3 CommandBuffer (`L CB -> 1 CB`).
;; Uses CLOS-MOP `RoutedAttnWavePolicy.` (`wavefront-admit-concurrent-routed-bank`, R3)
;; to enable barrier-free `MTLDispatchTypeConcurrent` ONLY when BOTH output-vs-output (WAW)
;; AND output-vs-input `{q, k, v, kept}` (cross-layer RAW/WAR) are strictly disjoint
;; (`stats-buf-id` uses `atomic_fetch_add_explicit`), failing closed to deterministic
;; in-CB serial order whenever any WAW or cross-layer RAW/WAR alias exists!
(def (routed-attn-bank-exec-all-layers!
       (bank : routed-attn-bank)
       allow-full-parity?: (allow-full? : :boolean := #f)
       use-o-snap?: (use-o-snap? : :boolean := #f))
  (using (b bank :- routed-attn-bank)
    (let ((n (vector-length b.layers)))
      (if (or b.freed? (fx<= n 0))
        (values 'invalid-bank 0 0 0 (make-vector 0 'rejected-fail-closed))
        (let* ((cur-ep  (gpu-prog-emuu-kv-write-epoch b.prog))
               (cur-cep (gpu-prog-emuu-kv-compaction-epoch b.prog))
               (st-vec  (make-vector n 'rejected-fail-closed))
               (specs   '())
               (adms    '()))
          (do ((i 0 (fx+ i 1))) ((fx>= i n))
            (using (s (vector-ref b.layers i) :- routed-attn-layer-slot)
              (let ((adm? (or (and allow-full?
                                   (fx> s.routed-kept-count 0)
                                   (fx= s.routed-kept-count s.routed-n-blocks)
                                   (fx= cur-ep s.route-epoch)
                                   (fx= cur-cep s.route-compaction-epoch))
                              (six-law-routed-blocklist-admit?
                                b.routing-track s.swa-window 1 0
                                cur-ep s.route-epoch cur-cep s.route-compaction-epoch
                                s.routed-n-blocks s.routed-kept-blocks
                                s.kv-bytes-per-block s.observer-bytes))))
                (when adm?
                  (let ((o-use (if (and use-o-snap? (fx>= s.o-snap-bid 0)) s.o-snap-bid s.o-bid))
                        (q-use (if (and allow-full? (fx>= s.q-tap-epoch 0)) s.q-snap-bid s.q-bid)))
                    (set! specs (cons (vector o-use q-use s.k-bid s.v-bid s.kept-bid) specs))
                    (set! adms (cons (vector i s o-use q-use) adms)))))))
          (let* ((ordered (reverse adms))
                 (m       (length ordered)))
            (if (fx<= m 0)
              (values 'rejected-fail-closed 0 0 0 st-vec)
              (let* ((tape  (%routed-ensure-tape! bank m))
                     (mode  (wavefront-admit-concurrent-routed-bank/fast
                              RoutedAttnWavePolicy. (reverse specs)))
                     (conc? (eq? mode 'concurrent))
                     (ok-st (if allow-full? 'full-parity 'routed-super32-silicon)))
                (let lp ((xs ordered) (ci 0))
                  (when (pair? xs)
                    (let* ((it    (car xs))
                           (o-use (:- (vector-ref it 2) :fixnum))
                           (q-use (:- (vector-ref it 3) :fixnum)))
                      (using (s (vector-ref it 1) :- routed-attn-layer-slot)
                        (let ((bufs `((0 ,(%h-dev q-use))
                                      (1 ,(%h-dev s.k-bid))
                                      (2 ,(%h-dev s.v-bid))
                                      (3 ,(%h-dev o-use))
                                      (4 ,(%h-dev s.kept-bid))
                                      (5 ,(%h-dev b.stats-buf-id)))))
                          (let-values (((pso tg-sz) (%select-routed-pso b s.head-dim)))
                            (%pack-tg! tape ci pso s.h-q 1 tg-sz bufs
                                       (%routed-layer-imms-u8 s s.routed-seq-len s.routed-kept-count s.routed-n-blocks))
                            (when conc? (tape-record-set-concurrent! tape ci #t)))))
                      (lp (cdr xs) (fx+ ci 1)))))
                (routed-attn-bank-reset-silicon-stats! b)
                (if (%submit-and-wait! b.prog tape m)
                  (let-values (((sk ev) (routed-attn-bank-read-silicon-stats! b)))
                    (for-each (lambda (it) (vector-set! st-vec (vector-ref it 0) ok-st)) ordered)
                    (values ok-st sk ev m st-vec))
                  (values 'gpu-submit-failed 0 0 0 st-vec))))))))))

;; Install track-gated Six-Law Routed Attention `op-rewriter` on `graph-tape-encoder`.
(def (routed-attn-bank-install-rewriter!
       (tenc : graph-tape-encoder)
       (bank : routed-attn-bank))
  (let* ((prev    (graph-tape-encoder-op-rewriter tenc))
         (prev-fn (and prev (cdr prev))))
    (using (b bank :- routed-attn-bank)
      (graph-tape-set-op-rewriter!
        tenc
        (list 'six-law-routed-attn (vector-length b.layers) b.routing-track (and prev (car prev)))
        (lambda (i op B emit-tg! rem)
          (let ((kind (u32vector-ref op 0)))
            (cond
              ((fx= kind +mg-op-gqa-attn+)
               (let ((slot (hash-get b.layers-by-op i)))
                 (if (or b.freed? (not (routed-attn-layer-slot? slot)))
                   (if prev-fn (prev-fn i op B emit-tg! rem) 0)
                   (using (s slot :- routed-attn-layer-slot)
                     (let* ((cur-ep  (gpu-prog-emuu-kv-write-epoch b.prog))
                            (cur-cep (gpu-prog-emuu-kv-compaction-epoch b.prog))
                            (pl      (gpu-program-tmp-plan-u8 b.prog))
                            (is-tree (if (and (u8vector? pl) (fx>= (u8vector-length pl) 4))
                                       (fxior (u8vector-ref pl 0)
                                              (fxarithmetic-shift-left (u8vector-ref pl 1) 8)
                                              (fxarithmetic-shift-left (u8vector-ref pl 2) 16)
                                              (fxarithmetic-shift-left (u8vector-ref pl 3) 24))
                                       0))
                            (step-seq (fxmin (fx+ (gpu-prog-pos b.prog) 1) s.kv-cap))
                            (admit?  (and (fx= s.routed-seq-len step-seq)
                                          (six-law-routed-blocklist-admit?
                                            b.routing-track s.swa-window B is-tree
                                            cur-ep s.route-epoch cur-cep s.route-compaction-epoch
                                            s.routed-n-blocks s.routed-kept-blocks
                                            s.kv-bytes-per-block s.observer-bytes))))
                       (if admit?
                         (let-values (((pso tg-sz) (%select-routed-pso b s.head-dim)))
                           (let ((full-b (* s.routed-n-blocks s.kv-bytes-per-block))
                                 (eff-b  (six-law-layer-kv-bpat-bytes
                                           #t s.routed-n-blocks s.routed-kept-count
                                           s.kv-bytes-per-block s.observer-bytes)))
                             (emit-tg!
                               pso s.h-q 1 1 tg-sz 1 1
                               (%routed-layer-bufs s b.stats-buf-id)
                               `((6 ,s.h-q ,s.h-kv ,s.routed-seq-len ,s.head-dim)
                                 (7 ,s.routed-kept-count ,s.routed-n-blocks ,s.gated-q ,s.kv-cap)
                                 (8 ,s.scale-u32 0)))
                             (set! s.rewritten-waves (fx+ s.rewritten-waves 1))
                             (set! s.total-full-kv-bytes (+ s.total-full-kv-bytes full-b))
                             (set! s.total-bpat-kv-bytes (+ s.total-bpat-kv-bytes eff-b))
                             1))
                         (begin
                           (set! s.fallback-waves (fx+ s.fallback-waves 1))
                           (when (not (eq? b.routing-track +six-law-track-star-causal-routed-top-m+))
                             (set! s.strict-rejects (fx+ s.strict-rejects 1)))
                           (when (and (eq? b.routing-track +six-law-track-star-causal-routed-top-m+)
                                      (fx> s.routed-kept-count 0)
                                      (>= s.observer-bytes
                                          (* (fxmax 0 (fx- s.routed-n-blocks s.routed-kept-count))
                                             s.kv-bytes-per-block)))
                             (set! s.maxwell-rejects (fx+ s.maxwell-rejects 1)))
                           (if prev-fn (prev-fn i op B emit-tg! rem) 0))))))))
              (prev-fn (prev-fn i op B emit-tg! rem))
              (else 0))))))
    (graph-tape-invalidate-tapes! tenc)
    prev))

(def (routed-attn-bank-restore-rewriter! (tenc : graph-tape-encoder) prev) => :void
  (if prev
    (graph-tape-set-op-rewriter! tenc (car prev) (cdr prev))
    (graph-tape-clear-op-rewriter! tenc))
  (graph-tape-invalidate-tapes! tenc)
  (void))

(def (with-routed-attention-rewriter (tenc : graph-tape-encoder) (bank : routed-attn-bank) thunk
       tap-q-and-o?: (tap? : :boolean := #f))
  (let ((prev-rw   (routed-attn-bank-install-rewriter! tenc bank))
        (prev-post (graph-tape-encoder-post-op-hook tenc)))
    (using (b bank :- routed-attn-bank)
      (when (and tap? (fx>= b.p-copy-rows 0) (not b.freed?))
        (let ((prev-pfn (and prev-post (cdr prev-post))))
          (graph-tape-set-post-op-hook!
            tenc
            (list 'six-law-q-tap (vector-length b.layers) (and prev-post (car prev-post)))
            (lambda (j op B emit-t ndy!)
              (when (and (fx= B 1) (fx= (u32vector-ref op 0) +mg-op-gqa-attn+))
                (let ((slot (hash-get b.layers-by-op j)))
                  (when (routed-attn-layer-slot? slot)
                    (using (s slot :- routed-attn-layer-slot)
                      (let ((q-el (fx* (if (fx> s.gated-q 0) (fx* 2 s.h-q) s.h-q) s.head-dim))
                            (o-el (fx* s.h-q s.head-dim)))
                        (emit-t b.p-copy-rows 1 1 1 256 1 1
                                `((0 ,(%h-dev s.q-bid)) (1 ,(%h-dev s.q-snap-bid)))
                                `((2 ,q-el)))
                        (emit-t b.p-copy-rows 1 1 1 256 1 1
                                `((0 ,(%h-dev s.o-bid)) (1 ,(%h-dev s.o-snap-bid)))
                                `((2 ,o-el)))
                        (set! s.q-tap-epoch (gpu-prog-emuu-kv-write-epoch b.prog))
                        (ndy!))))))
              (when prev-pfn (prev-pfn j op B emit-t ndy!)))))
        (graph-tape-invalidate-tapes! tenc)))
    (try
      (thunk)
      (finally
        (if prev-post
          (graph-tape-set-post-op-hook! tenc (car prev-post) (cdr prev-post))
          (graph-tape-clear-post-op-hook! tenc))
        (routed-attn-bank-restore-rewriter! tenc prev-rw)))))

(def (routed-attn-bank-stats (bank : routed-attn-bank)) => :list
  (using (b bank :- routed-attn-bank)
    (let-values (((hw-sk hw-ev) (routed-attn-bank-read-silicon-stats! b)))
      (let* ((n (vector-length b.layers))
             (layers-info
               (let lp ((i 0) (acc '()))
                 (if (fx>= i n)
                   (reverse acc)
                   (using (s (vector-ref b.layers i) :- routed-attn-layer-slot)
                     (lp (fx+ i 1)
                         (cons `((layer-idx       . ,s.layer-idx)
                                 (op-idx          . ,s.op-idx)
                                 (head-dim        . ,s.head-dim)
                                 (n-blocks        . ,s.routed-n-blocks)
                                 (kept-count      . ,s.routed-kept-count)
                                 (rewritten-waves . ,s.rewritten-waves)
                                 (fallback-waves  . ,s.fallback-waves)
                                 (strict-rejects  . ,s.strict-rejects)
                                 (maxwell-rejects . ,s.maxwell-rejects)
                                 (full-kv-bytes   . ,s.total-full-kv-bytes)
                                 (bpat-kv-bytes   . ,s.total-bpat-kv-bytes))
                               acc)))))))
        `((routing-track      . ,b.routing-track)
          (global-f16-layers  . ,n)
          (hw-blocks-skipped  . ,hw-sk)
          (hw-blocks-eval     . ,hw-ev)
          (freed?             . ,b.freed?)
          (layers             . ,layers-info))))))

(.def SixLawRoutedAttentionBank.
  lib-slot:              +gqa-routed-super32-lib-slot+
  discover!:             routed-attn-bank-discover!
  free!:                 routed-attn-bank-free!
  set-track!:            routed-attn-bank-set-track!
  stage-layer-route!:    routed-attn-bank-stage-layer-route!
  install-rewriter!:     routed-attn-bank-install-rewriter!
  with-rewriter:         with-routed-attention-rewriter
  stats:                 routed-attn-bank-stats)
