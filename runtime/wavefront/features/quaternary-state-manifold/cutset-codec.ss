;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/cutset-codec
;;; Feature:   `(wavefront +quaternary-state-manifold)` — Live GPU `Σ_c^(4)`
;;;            Split-Merkle Cut-Set Serializer/Deserializer for `Bucket-3`
;;;            (`2 x 8 MiB` Ping-Pong) `SIGKILL` Hot Takeover & Lean-Verified
;;;            Failover / `Bucket-1` Heterogeneous Cartridge Oracles.
;;;
;;; Pure Scheme over `device-program.ss` (`gpu-prog-read-u8!` / `gpu-prog-write-u8!`):
;;; ZERO new C11 primitives, ZERO direct C/FFI, `< 350 LOC`.

(import :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-ref-u16-le u8-ref-u32-le u8-ref-u64-le
                 u8-put-u16-le! u8-put-u32-le! u8-put-u64-le!
                 pack-gpu-blit-copy-256b!)
        (only-in :tao3k/kontinuum/std/ops/hash-ops
                 fnv64-u8vector-range fnv64-u8vector-striped4)
        "../../device-program.ss"
        "./func.ss")

(export
  +kgs4-cutset-magic+
  +kgs4-cutset-hdr-bytes+
  +kgs4-default-slab-cap+
  (struct-out gpu-cutset-slab-header)
  (struct-out gpu-cutset-bundle)
  (struct-out gpu-cutset-restore-report)
  gpu-prog-compute-checkpoint-fingerprint
  gpu-prog-collect-quaternary-segments
  gpu-cutset-compute-merkle-spine
  gpu-prog-serialize-quaternary-cutset
  gpu-cutset-pack-cadence-slab
  gpu-cutset-parse-slab-header
  gpu-cutset-reassemble-and-restore!
  gpu-cutset-release-stage-bank!)

(declare (block) (standard-bindings) (extended-bindings))

(def +kgs4-cutset-magic+        #x3453474B) ; 'KGS4'
(def +kgs4-cutset-hdr-bytes+    64)
(def +kgs4-default-slab-cap+    7864320)    ; 7.5 MiB (fits strictly inside Bucket-3)
(def +kgs4-max-stage-chunk+     33554432)   ; 32 MiB bounded 1-CB private-KV staging window

;; Zero-ABI-break identity-keyed grow-only persistent staging bank per `prog`:
;; `#(stage-bid stage-cap cbuf-u8 tape-u8)` eliminates per-call Metal buffer alloc/free
;; and multi-MiB Gambit still-object GC pauses during cut-set capture & restore.
(def +cutset-stage-banks+ (make-concurrent-table 16 eq? eq?-hash))

(def (%cutset-get-stage-bank! prog)
  (or (concurrent-table-ref +cutset-stage-banks+ prog #f)
      (let ((bnk (vector -1 0 (make-u8vector 64 0) (make-u8vector (fx* 32 +dev-disp-bytes+) 0))))
        (concurrent-table-set! +cutset-stage-banks+ prog bnk)
        bnk)))

(def (%cutset-ensure-stage! prog (need-bytes : :fixnum))
  (let* ((bnk (:- (%cutset-get-stage-bank! prog) :vector))
         (nb  (fxmax 64 need-bytes))
         (bid (:- (vector-ref bnk 0) :fixnum))
         (cap (:- (vector-ref bnk 1) :fixnum))
         (cb  (:- (vector-ref bnk 2) :u8vector)))
    (when (or (fx< bid 0) (fx< cap nb))
      (let ((nbid (gpu-prog-alloc-raw-buf! prog nb 0)))
        (when (fx< nbid 0) (error "cutset-codec: failed to allocate Shared staging buffer" nb))
        (when (fx>= bid 0) (gpu-prog-free-buf! prog bid))
        (vector-set! bnk 0 nbid)
        (vector-set! bnk 1 nb)
        (set! bid nbid)))
    (when (fx< (u8vector-length cb) nb)
      (let ((ncb (make-u8vector nb 0)))
        (vector-set! bnk 2 ncb)
        (set! cb ncb)))
    (values bid cb)))

(def (%cutset-ensure-tape! prog (nd : :fixnum)) => :u8vector
  (let* ((bnk  (:- (%cutset-get-stage-bank! prog) :vector))
         (need (fx* (fxmax 1 nd) +dev-disp-bytes+))
         (cur  (:- (vector-ref bnk 3) :u8vector)))
    (if (fx>= (u8vector-length cur) need)
      cur
      (let ((nt (make-u8vector (fxmax need (fx* 2 (u8vector-length cur))) 0)))
        (vector-set! bnk 3 nt)
        nt))))

(def (gpu-cutset-release-stage-bank! prog) => :void
  (let ((bnk (concurrent-table-ref +cutset-stage-banks+ prog #f)))
    (when (vector? bnk)
      (let ((bid (:- (vector-ref bnk 0) :fixnum)))
        (when (fx>= bid 0)
          (gpu-prog-free-buf! prog bid)
          (vector-set! bnk 0 -1)
          (vector-set! bnk 1 0)))
      (concurrent-table-delete! +cutset-stage-banks+ prog)))
  (void))

;; Submit all `(src-b src-off dst-b dst-off sz)` hardware DMA blits for a Private-KV
;; cut-set chunk in ONE Metal 3 `MTLBlitCommandEncoder` CommandBuffer (`N_priv CB -> 1 CB`,
;; `1` sync + `gpu-prog-release-tickets!`), fail-closed to sequential `gpu-prog-copy-buf!`.
(def (%cutset-submit-1cb-blits! prog (ops : :list)) => :void
  (let ((nd (length ops)))
    (when (fx> nd 0)
      (let ((fits32?
              (and (gpu-program? prog)
                   (let lp ((xs ops))
                     (or (null? xs)
                         (let* ((o (car xs)) (so (vector-ref o 1)) (doff (vector-ref o 3)) (sz (vector-ref o 4)))
                           (and (>= so 0) (< so 4294967296) (>= doff 0) (< doff 4294967296)
                                (> sz 0) (< sz 4294967296) (lp (cdr xs)))))))))
        (if (not fits32?)
          (for-each
            (lambda (o)
              (gpu-prog-copy-buf! prog (vector-ref o 0) (vector-ref o 1)
                                  prog (vector-ref o 2) (vector-ref o 3) (vector-ref o 4)))
            ops)
          (let ((tape (%cutset-ensure-tape! prog nd)))
            (let lp ((xs ops) (ci 0))
              (when (pair? xs)
                (let ((o (car xs)))
                  (pack-gpu-blit-copy-256b!
                    tape ci (vector-ref o 0) (vector-ref o 2)
                    (vector-ref o 4) (vector-ref o 1) (vector-ref o 3)))
                (lp (cdr xs) (fx+ ci 1))))
            (let ((tk (gpu-prog-submit-tape! prog tape nd 0)))
              (if (fx< tk 0)
                (for-each
                  (lambda (o)
                    (gpu-prog-copy-buf! prog (vector-ref o 0) (vector-ref o 1)
                                        prog (vector-ref o 2) (vector-ref o 3) (vector-ref o 4)))
                  ops)
                (begin
                  (gpu-prog-wait-ticket! prog tk)
                  (gpu-prog-release-tickets! prog)))))))))
  (void))

;; Partition Private segments (`#(bh sz raw-off)`) into bounded `<= +kgs4-max-stage-chunk+`
;; 1-CB batches, returning `(values batches-list max-batch-bytes)`.
(def (%cutset-chunk-priv-segs (priv-segs : :list))
  (let lp ((xs priv-segs) (cur '()) (cur-b 0) (batches '()) (max-b 0))
    (if (null? xs)
      (if (null? cur)
        (values (reverse batches) max-b)
        (values (reverse (cons (cons (reverse cur) cur-b) batches)) (fxmax max-b cur-b)))
      (let* ((it (car xs))
             (sz (:- (vector-ref it 1) :fixnum)))
        (if (and (pair? cur) (fx> (fx+ cur-b sz) +kgs4-max-stage-chunk+))
          (lp xs '() 0 (cons (cons (reverse cur) cur-b) batches) (fxmax max-b cur-b))
          (lp (cdr xs) (cons it cur) (fx+ cur-b sz) batches max-b))))))

(defstruct gpu-cutset-slab-header
  ((magic             : :integer)
   (slab-idx          : :fixnum)
   (total-slabs       : :fixnum)
   (payload-bytes     : :fixnum)
   (layout-digest-u32 : :integer)
   (weight-merkle-lo  : :integer)
   (cut-pos           : :fixnum)
   (dred-epoch        : :fixnum)
   (plasticity-epoch  : :fixnum)
   (next-in-tok       : :fixnum)
   (merkle-spine-lo   : :integer)
   (slab-fnv64        : :integer)
   (commit-gen        : :integer))
  id: tao3k/kontinuum#gpu-cutset-slab-header
  final: #t)

(defstruct gpu-cutset-bundle
  ((weight-merkle-lo  : :integer)
   (layout-digest-u32 : :integer)
   (cut-pos           : :fixnum)
   (dred-epoch        : :fixnum)
   (plasticity-epoch  : :fixnum)
   (next-in-tok       : :fixnum)
   (merkle-spine-lo   : :integer)
   (total-raw-bytes   : :fixnum)
   (slabs-vec         : :vector)
   (slab-fnvs-vec     : :vector))
  id: tao3k/kontinuum#gpu-cutset-bundle
  final: #t)

(defstruct gpu-cutset-restore-report
  ((ok?               : :boolean)
   (status            : :symbol)
   (cut-pos           : :fixnum)
   (dred-epoch        : :fixnum)
   (plasticity-epoch  : :fixnum)
   (next-in-tok       : :fixnum)
   (buffers-restored  : :fixnum)
   (bytes-restored    : :fixnum)
   (merkle-spine-lo   : :integer))
  id: tao3k/kontinuum#gpu-cutset-restore-report
  final: #t)

;; ── Deterministic Live GPU Checkpoint Fingerprint & Active Segment Introspection ──

(def (%scan-gqa-kv-descriptors prog) => :list
  (let* ((nops (:- (gpu-prog-op-count prog) :fixnum))
         (nb   (:- (gpu-program-n-bufs prog) :fixnum))
         (op   (make-u32vector 40 0)))
    (:- (let lp ((i 0) (lidx 0) (acc '()))
          (if (fx>= i nops)
            (reverse acc)
            (begin
              (gpu-prog-read-op prog i op)
              (if (fx= (u32vector-ref op 0) +mg-op-gqa-attn+)
                (let* ((bk   (u32vector-ref op 2))
                       (bv   (u32vector-ref op 3))
                       (bs32 (u32vector-ref op 5))
                       (nkv  (u32vector-ref op 26))
                       (hd   (u32vector-ref op 27))
                       (has-s32? (and (fx< bs32 nb) (not (fx= bs32 bk)) (not (fx= bs32 bv)))))
                  (lp (fx+ i 1) (fx+ lidx 1)
                      (cons (vector lidx bk bv (if has-s32? bs32 -1) nkv hd) acc)))
                (lp (fx+ i 1) lidx acc)))))
        :list)))

(def (gpu-prog-compute-checkpoint-fingerprint prog)
  (let* ((rbufs (gpu-prog-runtime-bufs prog))
         (rents (vector-ref rbufs 7))
         (gqas  (%scan-gqa-kv-descriptors prog))
         (nops  (:- (gpu-prog-op-count prog) :fixnum))
         (voc   (:- (gpu-prog-vocab-size prog) :fixnum))
         (nb    (:- (gpu-program-n-bufs prog) :fixnum))
         (mseq  (:- (gpu-prog-max-seq prog) :fixnum))
         (nrec  (length rents))
         (ngqa  (length gqas))
         (buf   (make-u8vector (fx+ 24 (fx+ (fx* nrec 8) (fx* ngqa 16))) 0)))
    (u8-put-u32-le! buf 0  voc)
    (u8-put-u32-le! buf 4  nops)
    (u8-put-u32-le! buf 8  0)
    (u8-put-u32-le! buf 12 mseq)
    (u8-put-u32-le! buf 16 nrec)
    (u8-put-u32-le! buf 20 ngqa)
    (let lp ((xs rents) (off 24))
      (when (pair? xs)
        (let* ((e  (car xs))
               (bh (vector-ref e 0))
               (sz (:- (gpu-prog-buf-byte-size prog bh) :fixnum)))
          (u8-put-u32-le! buf off bh)
          (u8-put-u32-le! buf (fx+ off 4) sz)
          (lp (cdr xs) (fx+ off 8)))))
    (let lp ((xs gqas) (off (fx+ 24 (fx* nrec 8))))
      (when (pair? xs)
        (let ((d (car xs)))
          (u8-put-u32-le! buf off (vector-ref d 1))
          (u8-put-u32-le! buf (fx+ off 4) (vector-ref d 2))
          (u8-put-u32-le! buf (fx+ off 8) (vector-ref d 4))
          (u8-put-u32-le! buf (fx+ off 12) (vector-ref d 5))
          (lp (cdr xs) (fx+ off 16)))))
    (let* ((wmerkle (fnv64-u8vector-range buf 0 (u8vector-length buf)))
           (layout  (bitwise-and (bitwise-xor (arithmetic-shift wmerkle -32) wmerkle) #xFFFFFFFF)))
      (values wmerkle layout))))

(def (gpu-prog-collect-quaternary-segments prog) => :list
  (let* ((rbufs (gpu-prog-runtime-bufs prog))
         (rents (vector-ref rbufs 7))
         (gqas  (%scan-gqa-kv-descriptors prog))
         (lkv   (gpu-prog-layer-emuu-kv-pos prog))
         (pos   (:- (gpu-prog-pos prog) :fixnum))
         (acc   '()))
    (for-each
      (lambda (e)
        (let* ((bh (:- (vector-ref e 0) :fixnum))
               (sz (:- (gpu-prog-buf-byte-size prog bh) :fixnum)))
          (when (fx> sz 0) (set! acc (cons (vector bh 1 sz) acc)))))
      rents)
    (for-each
      (lambda (d)
        (let* ((lidx (:- (vector-ref d 0) :fixnum))
               (bk   (:- (vector-ref d 1) :fixnum))
               (bv   (:- (vector-ref d 2) :fixnum))
               (bs32 (:- (vector-ref d 3) :fixnum))
               (nkv  (:- (vector-ref d 4) :fixnum))
               (hd   (:- (vector-ref d 5) :fixnum))
               (lpos (if (and (u32vector? lkv) (fx< lidx (u32vector-length lkv)))
                       (fxmax pos (u32vector-ref lkv lidx))
                       pos))
               (kv-b (fxmin (:- (gpu-prog-buf-byte-size prog bk) :fixnum)
                            (fx* (fx* lpos (fx* nkv hd)) 2))))
          (when (fx> kv-b 0)
            (set! acc (cons (vector bk 2 kv-b) acc))
            (set! acc (cons (vector bv 2 kv-b) acc)))
          (when (and (fx>= bs32 0) (fx> lpos 0))
            (let* ((blks (fxquotient (fx+ lpos 31) 32))
                   (s32b (fxmin (:- (gpu-prog-buf-byte-size prog bs32) :fixnum)
                                (fx* (fx* blks (fx* nkv hd)) 4))))
              (when (fx> s32b 0)
                (set! acc (cons (vector bs32 3 s32b) acc)))))))
      gqas)
    (:- (reverse acc) :list)))

(def (gpu-cutset-compute-merkle-spine (slab-fnvs : :vector)) => :integer
  (let* ((n (vector-length slab-fnvs))
         (b (make-u8vector (fx* n 8) 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (u8-put-u64-le! b (fx* i 8) (vector-ref slab-fnvs i)))
    (:- (fnv64-u8vector-range b 0 (u8vector-length b)) :integer)))

(def (%slab-fnv64 (u8 : :u8vector) (off : :fixnum) (len : :fixnum)) => :integer
  (:- (if (fx>= len 1048576)
        (fnv64-u8vector-striped4 u8 off (fx+ off len))
        (fnv64-u8vector-range u8 off (fx+ off len)))
      :integer))

(def (%pack-kgs4-hdr!
       (dst : :u8vector) (slab-idx : :fixnum) (total-slabs : :fixnum)
       (pay-bytes : :fixnum) (layout-u32 : :integer) (wmerkle : :integer)
       (cut-pos : :fixnum) (dred-ep : :fixnum) (plast-ep : :fixnum)
       (next-tok : :fixnum) (spine-lo : :integer) (sfnv : :integer) (cgen : :integer)) => :void
  (u8-put-u32-le! dst 0  +kgs4-cutset-magic+)
  (u8-put-u16-le! dst 4  slab-idx)
  (u8-put-u16-le! dst 6  total-slabs)
  (u8-put-u32-le! dst 8  pay-bytes)
  (u8-put-u32-le! dst 12 layout-u32)
  (u8-put-u64-le! dst 16 wmerkle)
  (u8-put-u32-le! dst 24 cut-pos)
  (u8-put-u32-le! dst 28 dred-ep)
  (u8-put-u32-le! dst 32 plast-ep)
  (u8-put-u32-le! dst 36 next-tok)
  (u8-put-u64-le! dst 40 spine-lo)
  (u8-put-u64-le! dst 48 sfnv)
  (u8-put-u64-le! dst 56 cgen)
  (void))

;; Serialize live Metal GPU `Σ_c^(4)` cut-set into `K` Split-Merkle slabs (`<= max-slab-bytes`).
(def (gpu-prog-serialize-quaternary-cutset
       prog (next-in-tok : :fixnum)
       dred-epoch:       (dred-ep : :fixnum := 1)
       plasticity-epoch: (plast-ep : :fixnum := 1)
       max-slab-bytes:   (max-slab : :fixnum := +kgs4-default-slab-cap+)
       commit-gen-base:  (cgen-base : :integer := 1)) => gpu-cutset-bundle
  (let-values (((wmerkle layout-u32) (gpu-prog-compute-checkpoint-fingerprint prog))
               ((cut-pos lkv-snap comp?) (gpu-prog-snapshot-oopp-cursors prog)))
    (let* ((segs     (gpu-prog-collect-quaternary-segments prog))
           (nseg     (length segs))
           (nlkv     (if (u32vector? lkv-snap) (u32vector-length lkv-snap) 0))
           (meta-len (fx+ 16 (fx+ (fx* nlkv 4) (fx* nseg 12))))
           (data-len (let lp ((xs segs) (tot 0))
                       (if (null? xs) tot (lp (cdr xs) (fx+ tot (:- (vector-ref (car xs) 2) :fixnum))))))
           (raw-len  (fx+ meta-len data-len))
           (raw      (make-u8vector raw-len 0)))
      (u8-put-u32-le! raw 0  nseg)
      (u8-put-u32-le! raw 4  nlkv)
      (u8-put-u32-le! raw 8  (if comp? 1 0))
      (u8-put-u32-le! raw 12 (:- cut-pos :fixnum))
      (do ((i 0 (fx+ i 1))) ((fx>= i nlkv))
        (u8-put-u32-le! raw (fx+ 16 (fx* i 4)) (u32vector-ref lkv-snap i)))
      (let ((tab-off (fx+ 16 (fx* nlkv 4))))
        (let lp ((xs segs) (i 0))
          (when (pair? xs)
            (let ((s (car xs)) (o (fx+ tab-off (fx* i 12))))
              (u8-put-u32-le! raw o          (vector-ref s 0))
              (u8-put-u32-le! raw (fx+ o 4)  (vector-ref s 1))
              (u8-put-u32-le! raw (fx+ o 8)  (vector-ref s 2))
              (lp (cdr xs) (fx+ i 1))))))
      (let* ((bkinds (gpu-program-buf-kinds prog))
             (priv-rev '())
             (shared-max 0))
        ;; Pass 1: Read Shared buffers directly; collect Private buffers (`kind == 2`) for 1-CB blit.
        (let lp ((xs segs) (dst-off meta-len))
          (when (pair? xs)
            (let* ((s  (car xs))
                   (bh (:- (vector-ref s 0) :fixnum))
                   (sz (:- (vector-ref s 2) :fixnum)))
              (if (fx= (vector-ref bkinds bh) 2)
                (set! priv-rev (cons (vector bh sz dst-off) priv-rev))
                (set! shared-max (fxmax shared-max sz)))
              (lp (cdr xs) (fx+ dst-off sz)))))
        (when (fx> shared-max 0)
          (let ((scratch (make-u8vector (fxmax 64 shared-max) 0)))
            (let lp ((xs segs) (dst-off meta-len))
              (when (pair? xs)
                (let* ((s  (car xs))
                       (bh (:- (vector-ref s 0) :fixnum))
                       (sz (:- (vector-ref s 2) :fixnum)))
                  (unless (fx= (vector-ref bkinds bh) 2)
                    (gpu-prog-read-u8! prog bh 0 scratch sz)
                    (subu8vector-move! scratch 0 sz raw dst-off))
                  (lp (cdr xs) (fx+ dst-off sz)))))))
        ;; Pass 2: Batch ALL Private KV segments into 1 CB per bounded staging chunk (`N_priv CB -> 1 CB`)!
        (when (pair? priv-rev)
          (let-values (((batches max-cb) (%cutset-chunk-priv-segs (reverse priv-rev))))
            (let-values (((stage-b cbuf) (%cutset-ensure-stage! prog max-cb)))
              (for-each
                (lambda (batch)
                  (let ((items (car batch))
                        (tot-b (:- (cdr batch) :fixnum)))
                    (let lp ((xs items) (soff 0) (ops '()))
                      (if (null? xs)
                        (begin
                          (%cutset-submit-1cb-blits! prog (reverse ops))
                          (gpu-prog-read-u8! prog stage-b 0 cbuf tot-b)
                          (let cp ((ys items) (o 0))
                            (when (pair? ys)
                              (let* ((it   (car ys))
                                     (sz   (:- (vector-ref it 1) :fixnum))
                                     (doff (:- (vector-ref it 2) :fixnum)))
                                (subu8vector-move! cbuf o (fx+ o sz) raw doff)
                                (cp (cdr ys) (fx+ o sz))))))
                        (let* ((it (car xs))
                               (bh (:- (vector-ref it 0) :fixnum))
                               (sz (:- (vector-ref it 1) :fixnum)))
                          (lp (cdr xs) (fx+ soff sz)
                              (cons (vector bh 0 stage-b soff sz) ops)))))))
                batches)))))
      (let* ((eff-max (fxmin (fxmax 4096 max-slab)
                             (fx- +kgs4-bucket3-max-payload+ +kgs4-cutset-hdr-bytes+)))
             (nslabs  (fxmax 1 (fxquotient (fx+ raw-len (fx- eff-max 1)) eff-max)))
             (slabs   (make-vector nslabs #f))
             (fnvs    (make-vector nslabs 0)))
        (do ((si 0 (fx+ si 1))) ((fx>= si nslabs))
          (let* ((src-off (fx* si eff-max))
                 (plen    (fxmin eff-max (fx- raw-len src-off)))
                 (sbuf    (make-u8vector (fx+ +kgs4-cutset-hdr-bytes+ plen) 0)))
            (subu8vector-move! raw src-off (fx+ src-off plen) sbuf +kgs4-cutset-hdr-bytes+)
            (vector-set! slabs si sbuf)
            (vector-set! fnvs  si (%slab-fnv64 sbuf +kgs4-cutset-hdr-bytes+ plen))))
        (let ((spine (gpu-cutset-compute-merkle-spine fnvs)))
          (do ((si 0 (fx+ si 1))) ((fx>= si nslabs))
            (let* ((sbuf (:- (vector-ref slabs si) :u8vector))
                   (plen (fx- (u8vector-length sbuf) +kgs4-cutset-hdr-bytes+)))
              (%pack-kgs4-hdr!
                sbuf si nslabs plen layout-u32 wmerkle (:- cut-pos :fixnum)
                dred-ep plast-ep next-in-tok spine (vector-ref fnvs si) (+ cgen-base si))))
          (make-gpu-cutset-bundle
            wmerkle layout-u32 (:- cut-pos :fixnum) dred-ep plast-ep next-in-tok
            spine raw-len slabs fnvs))))))

;; Pack a verified `KGS4` Split-Merkle `Bucket-3` cadence checkpoint slab with `0` GPU calls.
(def (gpu-cutset-pack-cadence-slab
       (cut-pos : :fixnum) (dred-ep : :fixnum) (plast-ep : :fixnum)
       (vocab-digest : :fixnum) (dirty-bytes : :fixnum) (cgen : :integer)) => :u8vector
  (let ((buf (make-u8vector (fx+ +kgs4-cutset-hdr-bytes+ 32) 0)))
    (u8-put-u32-le! buf 64 cut-pos) (u8-put-u32-le! buf 68 dred-ep)
    (u8-put-u32-le! buf 72 plast-ep) (u8-put-u32-le! buf 76 vocab-digest)
    (u8-put-u32-le! buf 80 dirty-bytes) (u8-put-u64-le! buf 88 cgen)
    (let* ((fnv (:- (%slab-fnv64 buf +kgs4-cutset-hdr-bytes+ 32) :integer))
           (spn (gpu-cutset-compute-merkle-spine (vector fnv))))
      (%pack-kgs4-hdr! buf 0 1 32 0 0 cut-pos dred-ep plast-ep 0 spn fnv cgen)
      buf)))

(def (gpu-cutset-parse-slab-header (slab-u8 : :u8vector))
  (if (fx< (u8vector-length slab-u8) +kgs4-cutset-hdr-bytes+)
    #f
    (let* ((magic (u8-ref-u32-le slab-u8 0))
           (sidx  (u8-ref-u16-le slab-u8 4))
           (ntot  (u8-ref-u16-le slab-u8 6))
           (plen  (u8-ref-u32-le slab-u8 8)))
      (if (or (not (= magic +kgs4-cutset-magic+))
              (fx<= ntot 0) (fx>= sidx ntot)
              (not (fx= (fx+ +kgs4-cutset-hdr-bytes+ plen) (u8vector-length slab-u8))))
        #f
        (let ((sfnv (u8-ref-u64-le slab-u8 48)))
          (if (not (= sfnv (%slab-fnv64 slab-u8 +kgs4-cutset-hdr-bytes+ plen)))
            #f
            (make-gpu-cutset-slab-header
              magic sidx ntot plen
              (u8-ref-u32-le slab-u8 12) (u8-ref-u64-le slab-u8 16)
              (u8-ref-u32-le slab-u8 24) (u8-ref-u32-le slab-u8 28)
              (u8-ref-u32-le slab-u8 32) (u8-ref-u32-le slab-u8 36)
              (u8-ref-u64-le slab-u8 40) sfnv (u8-ref-u64-le slab-u8 56))))))))

;; Verify Split-Merkle cut-set slabs against live standby `prog` and restore GPU buffers `0-ULP`.
(def (gpu-cutset-reassemble-and-restore! prog (slabs-vec : :vector)) => gpu-cutset-restore-report
  (let ((n (vector-length slabs-vec)))
    (if (fx<= n 0)
      (make-gpu-cutset-restore-report #f 'empty-slabs 0 0 0 -1 0 0 0)
      (let-values (((exp-wm exp-ld) (gpu-prog-compute-checkpoint-fingerprint prog)))
        (let* ((hdrs (make-vector n #f))
               (fnvs (make-vector n 0))
               (tot-raw 0)
               (bad-st #f))
          (do ((i 0 (fx+ i 1))) ((or bad-st (fx>= i n)))
            (let* ((su8 (vector-ref slabs-vec i))
                   (hdr (and (u8vector? su8) (gpu-cutset-parse-slab-header (:- su8 :u8vector)))))
              (cond
                ((not (gpu-cutset-slab-header? hdr)) (set! bad-st 'bad-slab-integrity))
                (else
                 (using (h (:- hdr gpu-cutset-slab-header) :- gpu-cutset-slab-header)
                   (cond
                     ((or (not (fx= h.slab-idx i)) (not (fx= h.total-slabs n)))
                      (set! bad-st 'bad-slab-index))
                     ((or (not (= h.weight-merkle-lo exp-wm)) (not (= h.layout-digest-u32 exp-ld)))
                      (set! bad-st 'weight-merkle-mismatch))
                     (else
                      (vector-set! hdrs i h)
                      (vector-set! fnvs i h.slab-fnv64)
                      (set! tot-raw (fx+ tot-raw h.payload-bytes)))))))))
          (if bad-st
            (make-gpu-cutset-restore-report #f bad-st 0 0 0 -1 0 0 0)
            (let* ((h0    (:- (vector-ref hdrs 0) gpu-cutset-slab-header))
                   (spine (gpu-cutset-compute-merkle-spine fnvs)))
              (if (not (= spine (gpu-cutset-slab-header-merkle-spine-lo h0)))
                (make-gpu-cutset-restore-report #f 'merkle-spine-mismatch 0 0 0 -1 0 0 spine)
                ;; Zero-copy fast path for single-slab cutsets (`n == 1`): avoids allocating
                ;; a multi-MiB `raw` duplicate and eliminates Gambit GC stop-the-world stalls!
                (let* ((raw-base (if (fx= n 1) +kgs4-cutset-hdr-bytes+ 0))
                       (raw      (if (fx= n 1)
                                   (:- (vector-ref slabs-vec 0) :u8vector)
                                   (let ((r (make-u8vector tot-raw 0)) (off 0))
                                     (do ((i 0 (fx+ i 1))) ((fx>= i n) r)
                                       (let* ((su8  (:- (vector-ref slabs-vec i) :u8vector))
                                              (plen (fx- (u8vector-length su8) +kgs4-cutset-hdr-bytes+)))
                                         (subu8vector-move! su8 +kgs4-cutset-hdr-bytes+ (u8vector-length su8) r off)
                                         (set! off (fx+ off plen))))))))
                  (let* ((nseg (u8-ref-u32-le raw raw-base))
                         (nlkv (u8-ref-u32-le raw (fx+ raw-base 4)))
                         (comp? (not (fx= (u8-ref-u32-le raw (fx+ raw-base 8)) 0)))
                         (cpos (u8-ref-u32-le raw (fx+ raw-base 12)))
                         (lkv  (make-u32vector nlkv 0))
                         (tab-off (fx+ raw-base (fx+ 16 (fx* nlkv 4))))
                         (data-off (fx+ tab-off (fx* nseg 12)))
                         (cur-off data-off)
                         (restored-b 0))
                    (do ((i 0 (fx+ i 1))) ((fx>= i nlkv))
                      (u32vector-set! lkv i (u8-ref-u32-le raw (fx+ raw-base (fx+ 16 (fx* i 4))))))
                    (let* ((bkinds     (gpu-program-buf-kinds prog))
                           (priv-rev   '())
                           (shared-max 0))
                      (do ((i 0 (fx+ i 1))) ((fx>= i nseg))
                        (let* ((to (fx+ tab-off (fx* i 12)))
                               (bh (u8-ref-u32-le raw to))
                               (sz (u8-ref-u32-le raw (fx+ to 8))))
                          (if (fx= (vector-ref bkinds bh) 2)
                            (set! priv-rev (cons (vector bh sz cur-off) priv-rev))
                            (set! shared-max (fxmax shared-max sz)))
                          (set! cur-off (fx+ cur-off sz))
                          (set! restored-b (fx+ restored-b sz))))
                      (when (fx> shared-max 0)
                        (let ((scratch (make-u8vector (fxmax 64 shared-max) 0))
                              (roff    data-off))
                          (do ((i 0 (fx+ i 1))) ((fx>= i nseg))
                            (let* ((to (fx+ tab-off (fx* i 12)))
                                   (bh (u8-ref-u32-le raw to))
                                   (sz (u8-ref-u32-le raw (fx+ to 8))))
                              (unless (fx= (vector-ref bkinds bh) 2)
                                (subu8vector-move! raw roff (fx+ roff sz) scratch 0)
                                (gpu-prog-write-u8! prog bh 0 scratch sz))
                              (set! roff (fx+ roff sz))))))
                      (when (pair? priv-rev)
                        (let-values (((batches max-cb) (%cutset-chunk-priv-segs (reverse priv-rev))))
                          (let-values (((stage-b cbuf) (%cutset-ensure-stage! prog max-cb)))
                            (for-each
                              (lambda (batch)
                                (let ((items (car batch))
                                      (tot-b (:- (cdr batch) :fixnum)))
                                  (let lp ((xs items) (soff 0) (ops '()))
                                    (if (null? xs)
                                      (begin
                                        (gpu-prog-write-u8! prog stage-b 0 cbuf tot-b)
                                        (%cutset-submit-1cb-blits! prog (reverse ops)))
                                      (let* ((it   (car xs))
                                             (bh   (:- (vector-ref it 0) :fixnum))
                                             (sz   (:- (vector-ref it 1) :fixnum))
                                             (roff (:- (vector-ref it 2) :fixnum)))
                                        (subu8vector-move! raw roff (fx+ roff sz) cbuf soff)
                                        (lp (cdr xs) (fx+ soff sz)
                                            (cons (vector stage-b soff bh 0 sz) ops)))))))
                              batches)))))
                    (gpu-prog-restore-oopp-cursors! prog cpos lkv comp?)
                    (make-gpu-cutset-restore-report
                      #t 'restored cpos
                      (gpu-cutset-slab-header-dred-epoch h0)
                      (gpu-cutset-slab-header-plasticity-epoch h0)
                      (gpu-cutset-slab-header-next-in-tok h0)
                      nseg restored-b spine)))))))))))
