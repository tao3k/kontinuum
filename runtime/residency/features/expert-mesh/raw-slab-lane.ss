;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Cross-Host Bit-31 Zero-Serde Raw-Slab Federated Expert Transport
;;; (`runtime/residency/features/expert-mesh/raw-slab-lane.ss`, ADR-0074 ).
;;;
;;; Complements same-host `shm-slab-lane.ss` (zero-copy `MAP_SHARED`) with
;;; multi-host Thunderbolt 5 / 10GbE encrypted mTLS Bit-31 raw binary streaming
;;; (`ensemble-host-send-raw-slab! zero-copy?: #t`) across physical machines:
;;;   - Streams contiguous `(gate|up|down)` expert slabs in bounded `<= 64 KiB`
;;;     zero-serde Bit-31 chunks over striped mTLS data lanes.
;;;   - Reassembles with strict chunk-bounds checking (Lean 4 Theorem 22) and
;;;     fail-closed FNV-64 + `memcmp == 0` 0-ULP verification directly into the
;;;     receiving node's 16 KiB-aligned Tier-1 `oc_amx_pretrans` hot-expert pool!

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/runtime/residency/stratum-lazy-loader
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host)

(export +expert-raw-slab-default-chunk-bytes+
        expert-raw-slab-reassembler
        expert-raw-slab-reassembler?
        new-expert-raw-slab-reassembler
        expert-raw-slab-send!
        expert-raw-slab-ingest!
        expert-raw-slab-import!
        expert-raw-slab-reassembler-stats)

(def +expert-raw-slab-default-chunk-bytes+ 65536)

(def (%split-colon (s : :string)) => :list
  (let ((n (string-length s)))
    (let lp ((i 0) (start 0) (acc '()))
      (cond
       ((fx>= i n)
        (reverse (cons (substring s start n) acc)))
       ((char=? (string-ref s i) #\:)
        (lp (fx+ i 1) (fx+ i 1) (cons (substring s start i) acc)))
       (else (lp (fx+ i 1) start acc))))))

;; Tag format: `"exp-slab|<model>|<layer>|<expert>|<total_bytes>|<chunk_bytes>|<n_chunks>|<fnv64_hex>"`
(def (%encode-expert-tag (model-id : :string) (layer : :fixnum) (expert : :fixnum)
                         (total-bytes : :integer) (chunk-bytes : :fixnum)
                         (n-chunks : :fixnum) (fnv64 : :integer)) => :string
  (string-append "exp-slab:" model-id ":" (number->string layer) ":" (number->string expert)
                 ":" (number->string total-bytes) ":" (number->string chunk-bytes)
                 ":" (number->string n-chunks) ":" (number->string fnv64 16)))

(def (%parse-expert-tag (tag : :string))
  (let ((parts (%split-colon tag)))
    (and (fx= (length parts) 8)
         (equal? (list-ref parts 0) "exp-slab")
         (let ((mid    (list-ref parts 1))
               (layer  (string->number (list-ref parts 2)))
               (expert (string->number (list-ref parts 3)))
               (total  (string->number (list-ref parts 4)))
               (cbytes (string->number (list-ref parts 5)))
               (nch    (string->number (list-ref parts 6)))
               (fnv64  (string->number (list-ref parts 7) 16)))
           (and layer expert total cbytes nch fnv64
                (> total 0) (> cbytes 0) (> nch 0)
                (vector mid layer expert total cbytes nch fnv64))))))

;; Stream one expert's contiguous `(gate|up|down)` slab over encrypted mTLS striped Bit-31 raw lanes.
;; Returns `(values total-bytes fnv64 n-chunks)` on success, `(values 0 0 0)` on failure.
(def (expert-raw-slab-send! (ehost : ensemble-actor-host)
                            (peer-did : :string)
                            (actor-name : :string)
                            (model-id : :string)
                            (h : c4-lazy-handle)
                            (id : :symbol)
                            chunk-bytes: (chunk-bytes : :fixnum := +expert-raw-slab-default-chunk-bytes+))
  (let-values (((buf total fnv64) (c4-lazy-handle-export-expert-slab-u8 h id)))
    (if (or (not buf) (<= total 0) (<= chunk-bytes 0))
      (values 0 0 0)
      (let* ((coords   (c4-lazy-handle-node-coords h id))
             (layer    (:- (car coords) :fixnum))
             (expert   (:- (cdr coords) :fixnum))
             (stream   (fx+ (fx* layer 65536) expert))
             (n-chunks (quotient (+ total chunk-bytes -1) chunk-bytes))
             (tag      (%encode-expert-tag model-id layer expert total chunk-bytes n-chunks fnv64)))
        (let lp ((ci 0) (off 0))
          (when (fx< ci n-chunks)
            (let* ((clen  (min chunk-bytes (- total off)))
                   (slice (make-u8vector clen 0)))
              (subu8vector-move! (:- buf :u8vector) off (+ off clen) slice 0)
              (ensemble-host-send-raw-slab!
                ehost peer-did actor-name tag stream ci slice zero-copy?: #t)
              (lp (fx+ ci 1) (+ off clen)))))
        (values total fnv64 n-chunks)))))

(defstruct expert-raw-slab-reassembler
  ((gate           : :t)
   (inflight       : :t) ;; hash: tag -> #(buf seen-vec received-chunks received-bytes)
   (chunks-rx      : :t)
   (slabs-complete : :t)
   (chunks-rejected : :t))
  final: #t)

(def (new-expert-raw-slab-reassembler) => expert-raw-slab-reassembler
  (make-expert-raw-slab-reassembler
    (make-completion-fifo-gate 'expert-raw-slab-reassembler)
    (make-hash-table)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

;; Ingest one inbound Bit-31 `raw-slab` message.
;; Returns `#(model-id layer expert total-bytes expected-fnv64 full-u8)` once all chunks
;; arrive with exact byte coverage (Lean 4 Theorem 22), or `#f` while incomplete / rejected.
(def (expert-raw-slab-ingest! (r : expert-raw-slab-reassembler) (msg : :vector))
  (if (not (raw-slab-message? msg))
    #f
    (let* ((tag    (raw-slab-tag msg))
           (meta   (%parse-expert-tag tag))
           (ci     (raw-slab-block-idx msg))
           (bytes  (raw-slab-bytes msg))
           (clen   (u8vector-length bytes)))
      (if (not meta)
        (begin
          (atomic-fxbox-fetch-add! r.chunks-rejected 1 (memory-order relaxed))
          #f)
        (let* ((mid    (vector-ref meta 0))
               (layer  (vector-ref meta 1))
               (expert (vector-ref meta 2))
               (total  (vector-ref meta 3))
               (cbytes (vector-ref meta 4))
               (nch    (vector-ref meta 5))
               (fnv64  (vector-ref meta 6))
               (off    (* ci cbytes)))
          ;; Lean 4 Theorem 22 strict chunk bounds check: `0 < clen && off + clen <= total`
          (if (or (fx< ci 0) (fx>= ci nch) (fx<= clen 0) (> (+ off clen) total))
            (begin
              (atomic-fxbox-fetch-add! r.chunks-rejected 1 (memory-order relaxed))
              #f)
            (with-completion-fifo-gate r.gate
              (let ((st (or (hash-get r.inflight tag)
                            (let ((v (vector (make-u8vector total 0) (make-vector nch #f) 0 0)))
                              (hash-put! r.inflight tag v)
                              v))))
                (atomic-fxbox-fetch-add! r.chunks-rx 1 (memory-order relaxed))
                (let ((seen (:- (vector-ref st 1) :vector)))
                  (unless (vector-ref seen ci)
                    (subu8vector-move! bytes 0 clen (:- (vector-ref st 0) :u8vector) off)
                    (vector-set! seen ci #t)
                    (vector-set! st 2 (fx+ (:- (vector-ref st 2) :fixnum) 1))
                    (vector-set! st 3 (+ (vector-ref st 3) clen))))
                (if (and (fx= (:- (vector-ref st 2) :fixnum) nch)
                         (= (vector-ref st 3) total))
                  (let ((full-u8 (vector-ref st 0)))
                    (hash-remove! r.inflight tag)
                    (atomic-fxbox-fetch-add! r.slabs-complete 1 (memory-order relaxed))
                    (vector mid layer expert total fnv64 full-u8))
                  #f)))))))))

;; Fail-closed 0-ULP import of a completed cross-host raw slab directly into Tier-1 AMX hot pool!
;; Returns `2` (Tier-1 hot pool), `1` (HOT_RESIDENT), or `0` (rejected on digest/size/memcmp mismatch).
(def (expert-raw-slab-import! (assembled : :vector) (h : c4-lazy-handle) (id : :symbol))
  => :fixnum
  (let ((total   (vector-ref assembled 3))
        (fnv64   (vector-ref assembled 4))
        (full-u8 (:- (vector-ref assembled 5) :u8vector)))
    (if (not (= (u8vector-length full-u8) total))
      0
      (c4-lazy-handle-import-expert-slab-u8! h id full-u8 total fnv64))))

(def (expert-raw-slab-reassembler-stats (r : expert-raw-slab-reassembler)) => :list
  `((inflight . ,(hash-length r.inflight))
    (chunks-rx . ,(atomic-fxbox-ref r.chunks-rx (memory-order acquire)))
    (slabs-complete . ,(atomic-fxbox-ref r.slabs-complete (memory-order acquire)))
    (chunks-rejected . ,(atomic-fxbox-ref r.chunks-rejected (memory-order acquire)))))
