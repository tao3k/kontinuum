;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-merkle-index
;;;
;;; Constitutional Law 30 — `KONTMRK1` Binary Merkle Tree Builder & Unwind-Safe
;;; `HostBlockDeviceCap.` Authenticated Byte-Range Cold Slice Reader (`MK-1a`, `MK-1b`, `MK-4a`).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-file-info-type
                 host-file-info-size
                 host-storage-file-info)
        (only-in :tao3k/kontinuum/std/contracts/host-device-port-capability
                 host-block-device-open
                 host-block-device-seek
                 host-block-device-read
                 host-block-device-close!)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 host-crypto-sha256)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar-codec
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-merkle-range-hydration-policy)

(export
  +KONTMRK-REL-PATH+
  +HOT-REL-PATH+
  +CSR-REL-PATH+
  +CSC-REL-PATH+
  +COLD-REL-PATH+
  mrr-merkle-index-fault-count
  reset-mrr-merkle-index-fault-count!
  merkle-store-open-device-handle-count
  persistent-sediment-build-cold-merkle-u8
  merkle-range-read-chunk-slices)

(def +KONTMRK-REL-PATH+ "vertex/entity/cold_merkle/chunk0.kgar")
(def +HOT-REL-PATH+     "vertex/entity/structural_hot/chunk0.kgar")
(def +CSR-REL-PATH+     "edge/entity_mrr_relation_entity/ordered_by_source/chunk0.kgar")
(def +CSC-REL-PATH+     "edge/entity_mrr_relation_entity/ordered_by_dest/chunk0.kgar")
(def +COLD-REL-PATH+    "vertex/entity/verbatim_cold/chunk0.kgar")

(def *mrr-merkle-index-fault-count*  (make-atomic-fxbox 0))
(def *mrr-merkle-store-open-handles* (make-atomic-fxbox 0))

(def (mrr-merkle-index-fault-count) => :fixnum
  (atomic-fxbox-ref *mrr-merkle-index-fault-count* (memory-order acquire)))

(def (reset-mrr-merkle-index-fault-count!) => :void
  (atomic-fxbox-set! *mrr-merkle-index-fault-count* 0 (memory-order release))
  (void))

(def (merkle-store-open-device-handle-count) => :fixnum
  (atomic-fxbox-ref *mrr-merkle-store-open-handles* (memory-order acquire)))

(def (%idx-fault-false! _e) => :boolean
  (atomic-fxbox-fetch-add! *mrr-merkle-index-fault-count* 1 (memory-order acquire-release))
  #f)

(def (%idx-fault-void! _e) => :void
  (atomic-fxbox-fetch-add! *mrr-merkle-index-fault-count* 1 (memory-order acquire-release))
  (void))

(def (%sha256-u8 (u8 : :u8vector)) => :u8vector
  (:- (host-crypto-sha256 u8) :u8vector))

(def (%u8-eq? (a : :u8vector) (b : :u8vector)) => :boolean
  (let ((n (u8vector-length a)))
    (and (fx= n (u8vector-length b))
         (let lp ((i 0))
           (or (fx>= i n)
               (and (fx= (u8vector-ref a i) (u8vector-ref b i))
                    (lp (fx+ i 1))))))))

(def (%get-u32 (u8 : :u8vector) (pos : :fixnum)) => :fixnum
  (bitwise-ior
    (u8vector-ref u8 pos)
    (arithmetic-shift (u8vector-ref u8 (fx+ pos 1)) 8)
    (arithmetic-shift (u8vector-ref u8 (fx+ pos 2)) 16)
    (arithmetic-shift (u8vector-ref u8 (fx+ pos 3)) 24)))

(def (%cold-header-ok? (hdr-u8 : :u8vector)) => :boolean
  (and (u8vector? hdr-u8)
       (fx>= (u8vector-length hdr-u8) +KONTGAR-HEADER-BYTES+)
       (let ((mb (if (u8vector? +KONTGAR-MAGIC+) +KONTGAR-MAGIC+ (string->bytes +KONTGAR-MAGIC+))))
         (let lp ((i 0))
           (or (fx>= i 8)
               (and (fx= (u8vector-ref hdr-u8 i) (u8vector-ref mb i))
                    (lp (fx+ i 1))))))
       (fx= (%get-u32 hdr-u8 8) +KONTGAR-VERSION+)
       (fx= (%get-u32 hdr-u8 12) +KONTGAR-KIND-COLD+)))

(def (%regular-file-info (path : :string))
  (let ((fi (with-catch %idx-fault-false! (lambda () (host-storage-file-info path #f)))))
    (and fi (eq? (host-file-info-type fi) 'regular) fi)))

;; Unwind-safe `HostBlockDeviceCap.` bracket (`Theorem MK-4a`: `leaked-handles == 0`).
(def (%with-regular-block-device (path : :string) (fn : :procedure))
  (let ((fi (%regular-file-info path)))
    (if (not fi)
      #f
      (let* ((fsize (host-file-info-size fi))
             (dev   (with-catch %idx-fault-false!
                      (lambda () (host-block-device-open path #f)))))
        (if (not dev)
          #f
          (begin
            (atomic-fxbox-fetch-add! *mrr-merkle-store-open-handles* 1 (memory-order acquire-release))
            (let ((closed? #f))
              (def (close-once!)
                (unless closed?
                  (set! closed? #t)
                  (with-catch %idx-fault-void! (lambda () (host-block-device-close! dev) (void)))
                  (atomic-fxbox-fetch-add! *mrr-merkle-store-open-handles* -1 (memory-order acquire-release))))
              (with-catch
                (lambda (e)
                  (close-once!)
                  (%idx-fault-false! e))
                (lambda ()
                  (let ((res (fn dev fsize)))
                    (close-once!)
                    res))))))))))

(def (%dev-read-exact! dev (off : :fixnum) (len : :fixnum))
  (if (fx= len 0)
    (make-u8vector 0 0)
    (let ((buf (make-u8vector len 0)))
      (let ((spos (with-catch %idx-fault-false!
                    (lambda () (host-block-device-seek dev off 'set)))))
        (if (not (and (integer? spos) (= spos off)))
          #f
          (let lp ((pos 0))
            (if (fx>= pos len)
              buf
              (let ((n (with-catch %idx-fault-false!
                         (lambda () (host-block-device-read dev buf pos len)))))
                (if (and (fixnum? n) (fx> n 0))
                  (lp (fx+ pos n))
                  #f)))))))))

;; Build deterministic RFC-6962-style domain-separated `KONTMRK1` binary Merkle
;; tree over all `V` vertex slices of a verified `verbatim_cold/chunk0.kgar` buffer.
;; Returns `(values merkle-u8 root-hex vc leaf-cap depth)` or `(values #f "" 0 0 0)`.
(def (persistent-sediment-build-cold-merkle-u8 (cold-u8 : :u8vector))
  (if (not (%cold-header-ok? cold-u8))
    (values #f "" 0 0 0)
    (let* ((vc       (%get-u32 cold-u8 16))
           (body-tot (%get-u32 cold-u8 20))
           (hdr-off  (fx+ +KONTGAR-HEADER-BYTES+ (fx* (fx+ vc 1) 4)))
           (exp-len  (fx+ hdr-off body-tot)))
      (if (not (fx= (u8vector-length cold-u8) exp-len))
        (values #f "" 0 0 0)
        (let ((offs (make-u32vector (fx+ vc 1) 0)))
          (do ((i 0 (fx+ i 1))) ((fx> i vc))
            (u32vector-set! offs i (%get-u32 cold-u8 (fx+ +KONTGAR-HEADER-BYTES+ (fx* i 4)))))
          (if (not (and (fx= (u32vector-ref offs 0) 0)
                        (fx= (u32vector-ref offs vc) body-tot)
                        (let lp ((i 0))
                          (or (fx>= i vc)
                              (and (fx<= (u32vector-ref offs i) (u32vector-ref offs (fx+ i 1)))
                                   (lp (fx+ i 1)))))))
            (values #f "" 0 0 0)
            (let* ((cap   (merkle-tree-leaf-cap vc))
                   (depth (merkle-tree-depth cap))
                   (tot-n (merkle-tree-total-nodes cap))
                   (nodes (make-vector (fx+ tot-n 1) #f))
                   (pad-h (%sha256-u8 +KONTMRK-PAD-LEAF-PREIMAGE+)))
              (do ((v 0 (fx+ v 1))) ((fx>= v vc))
                (let* ((lo  (u32vector-ref offs v))
                       (hi  (u32vector-ref offs (fx+ v 1)))
                       (len (fx- hi lo))
                       (sl  (make-u8vector len 0)))
                  (when (fx> len 0)
                    (subu8vector-move! cold-u8 (fx+ hdr-off lo) (fx+ hdr-off hi) sl 0))
                  (vector-set! nodes (fx+ cap v)
                               (%sha256-u8 (merkle-leaf-preimage-u8 v lo len sl)))))
              (do ((v vc (fx+ v 1))) ((fx>= v cap))
                (vector-set! nodes (fx+ cap v) pad-h))
              (do ((k (fx- cap 1) (fx- k 1))) ((fx<= k 0))
                (let ((lh (:- (vector-ref nodes (fx* 2 k)) :u8vector))
                      (rh (:- (vector-ref nodes (fx+ (fx* 2 k) 1)) :u8vector)))
                  (vector-set! nodes k (%sha256-u8 (merkle-internal-preimage-u8 lh rh)))))
              (let* ((root-u8 (:- (vector-ref nodes 1) :u8vector))
                     (hdr-u8  (merkle-header-encode-u8 vc cap depth root-u8))
                     (out-u8  (make-u8vector (merkle-tree-file-bytes cap) 0)))
                (subu8vector-move! hdr-u8 0 +KONTMRK-HEADER-BYTES+ out-u8 0)
                (do ((k 1 (fx+ k 1))) ((fx> k tot-n))
                  (subu8vector-move!
                    (:- (vector-ref nodes k) :u8vector)
                    0 +KONTMRK-DIGEST-BYTES+
                    out-u8 (merkle-tree-node-byte-offset k)))
                (values out-u8 (hex-encode root-u8) vc cap depth)))))))))

(def (%decode-lp-str-slice (u8 : :u8vector) (pos : :fixnum) (lim : :fixnum))
  (if (fx> (fx+ pos 4) lim)
    (values #f pos)
    (let* ((len (%get-u32 u8 pos))
           (s   (fx+ pos 4))
           (e   (fx+ s len)))
      (if (or (fx< len 0) (fx> e lim))
        (values #f pos)
        (let ((sub (make-u8vector len 0)))
          (when (fx> len 0) (subu8vector-move! u8 s e sub 0))
          (values (bytes->string sub) e))))))

(def (%decode-verified-cell (eid : :string) (sl : :u8vector) (len : :fixnum))
  (let-values (((fid p1) (%decode-lp-str-slice sl 0 len)))
    (let-values (((did p2) (if (string? fid) (%decode-lp-str-slice sl p1 len) (values #f p1))))
      (let-values (((dig p3) (if (string? did) (%decode-lp-str-slice sl p2 len) (values #f p2))))
        (let-values (((pay p4) (if (string? dig) (%decode-lp-str-slice sl p3 len) (values #f p3))))
          (and (string? pay) (fx= p4 len)
               (make-micro-graphar-cold-cell eid fid did dig pay)))))))

;; Range-read ONLY `sel-vids` from `verbatim_cold/chunk0.kgar` + ONLY their
;; deduplicated `⌈log2(V)⌉` sibling hashes from `cold_merkle/chunk0.kgar` via
;; sanctioned `HostBlockDeviceCap.`, verifying every slice against `exp-root-hex`!
(def (merkle-range-read-chunk-slices
       (dir : :string)
       (vidx : micro-graphar-vertex-index)
       (sel-vids : :list)
       (exp-vc : :fixnum)
       (exp-cap : :fixnum)
       (exp-depth : :fixnum)
       (exp-root-hex : :string))
  (if (null? sel-vids)
    (values #t 'empty-chunk-cut '() 0 0 0 0)
    (let* ((cold-path (string-append dir "/" +COLD-REL-PATH+))
           (mrk-path  (string-append dir "/" +KONTMRK-REL-PATH+))
           (ents      (micro-graphar-vertex-index-entities-vec vidx))
           (vc        (micro-graphar-vertex-index-vertex-count vidx))
           (res
             (%with-regular-block-device cold-path
               (lambda (cold-dev cold-fsize)
                 (%with-regular-block-device mrk-path
                   (lambda (mrk-dev mrk-fsize)
                     (let* ((cold-hdr (%dev-read-exact! cold-dev 0 +KONTGAR-HEADER-BYTES+))
                            (mrk-hdr  (%dev-read-exact! mrk-dev 0 +KONTMRK-HEADER-BYTES+))
                            (minfo    (and (u8vector? mrk-hdr) (merkle-header-decode mrk-hdr))))
                       (if (not (and (u8vector? cold-hdr) (%cold-header-ok? cold-hdr)
                                     (merkle-header-info? minfo)))
                         (vector #f 'corrupt-cold-or-merkle-header '() 0 0 0 0)
                         (let* ((mi       (:- minfo merkle-header-info))
                                (c-vc     (%get-u32 cold-hdr 16))
                                (body-tot (%get-u32 cold-hdr 20))
                                (hdr-off  (fx+ +KONTGAR-HEADER-BYTES+ (fx* (fx+ c-vc 1) 4)))
                                (exp-csz  (fx+ hdr-off body-tot))
                                (exp-msz  (merkle-tree-file-bytes exp-cap))
                                (root-u8  (merkle-header-info-root-u8 mi)))
                           (if (not (and (fx= c-vc vc) (fx= vc exp-vc)
                                         (fx= (merkle-header-info-vertex-count mi) exp-vc)
                                         (fx= (merkle-header-info-leaf-cap mi) exp-cap)
                                         (fx= (merkle-header-info-depth mi) exp-depth)
                                         (= cold-fsize exp-csz)
                                         (= mrk-fsize exp-msz)
                                         (string=? (hex-encode root-u8) exp-root-hex)))
                             (vector #f 'merkle-header-or-size-mismatch '() 0 0 0 0)
                             (let ((sib-cache (make-hash-table))
                                   (cold-b    +KONTGAR-HEADER-BYTES+)
                                   (proof-b   +KONTMRK-HEADER-BYTES+)
                                   (dec-b     0)
                                   (proofs-n  0)
                                   (cells-rv  '()))
                               (let lp ((vs sel-vids))
                                 (if (null? vs)
                                   (vector #t 'ok (reverse cells-rv) dec-b cold-b proof-b proofs-n)
                                   (let* ((vid (:- (car vs) :fixnum))
                                          (o8  (and (fx>= vid 0) (fx< vid vc)
                                                    (%dev-read-exact!
                                                      cold-dev
                                                      (fx+ +KONTGAR-HEADER-BYTES+ (fx* vid 4)) 8))))
                                     (if (not (u8vector? o8))
                                       (vector #f 'cold-offset-read-failed '() 0 cold-b proof-b proofs-n)
                                       (let* ((lo  (%get-u32 o8 0))
                                              (hi  (%get-u32 o8 4))
                                              (len (fx- hi lo)))
                                         (set! cold-b (fx+ cold-b 8))
                                         (if (or (fx< lo 0) (fx< len 0) (fx> hi body-tot))
                                           (vector #f 'invalid-cold-slice-bounds '() 0 cold-b proof-b proofs-n)
                                           (let ((sl (%dev-read-exact! cold-dev (fx+ hdr-off lo) len)))
                                             (if (not (u8vector? sl))
                                               (vector #f 'cold-slice-read-failed '() 0 cold-b proof-b proofs-n)
                                               (begin
                                                 (set! cold-b (fx+ cold-b len))
                                                 (let fold ((steps (merkle-auth-path-steps vid exp-cap))
                                                            (cur   (%sha256-u8 (merkle-leaf-preimage-u8 vid lo len sl))))
                                                   (if (null? steps)
                                                     (if (not (%u8-eq? cur root-u8))
                                                       (vector #f 'merkle-proof-mismatch '() 0 cold-b proof-b proofs-n)
                                                       (let* ((eid  (vector-ref ents vid))
                                                              (cell (%decode-verified-cell eid sl len)))
                                                         (if (not (micro-graphar-cold-cell? cell))
                                                           (vector #f 'corrupt-verified-cold-slice '() 0 cold-b proof-b proofs-n)
                                                           (begin
                                                             (set! cells-rv (cons (cons eid cell) cells-rv))
                                                             (set! dec-b (fx+ dec-b (string-length (micro-graphar-cold-cell-verbatim-payload cell))))
                                                             (set! proofs-n (fx+ proofs-n 1))
                                                             (lp (cdr vs))))))
                                                     (let* ((st      (car steps))
                                                            (sib-idx (car st))
                                                            (sib-r?  (cdr st))
                                                            (cached  (hash-get sib-cache sib-idx))
                                                            (sib-u8  (or cached
                                                                         (let ((rd (%dev-read-exact!
                                                                                     mrk-dev
                                                                                     (merkle-tree-node-byte-offset sib-idx)
                                                                                     +KONTMRK-DIGEST-BYTES+)))
                                                                           (when (u8vector? rd)
                                                                             (set! proof-b (fx+ proof-b +KONTMRK-DIGEST-BYTES+))
                                                                             (hash-put! sib-cache sib-idx rd))
                                                                           rd))))
                                                       (if (not (u8vector? sib-u8))
                                                         (vector #f 'merkle-sibling-read-failed '() 0 cold-b proof-b proofs-n)
                                                         (let ((nxt (if sib-r?
                                                                      (%sha256-u8 (merkle-internal-preimage-u8 cur sib-u8))
                                                                      (%sha256-u8 (merkle-internal-preimage-u8 sib-u8 cur)))))
                                                           (fold (cdr steps) nxt))))))))))))))))))))))))))
      (if (vector? res)
        (values (vector-ref res 0) (vector-ref res 1) (vector-ref res 2)
                (vector-ref res 3) (vector-ref res 4) (vector-ref res 5) (vector-ref res 6))
        (values #f 'block-device-open-failed '() 0 0 0 0)))))
