;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Low-Level GGUF Metadata, Graph Builder Emitters, UTF-8/SPM Wire Utilities,
;;; and Pure MTP OOPP Sync Geometry (`models/mtl-graph/dsl-primitives.ss`).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops
                 hex-decode-byte utf8-trailing-incomplete-bytes)
        (only-in :tao3k/kontinuum/runtime/inference-engine/bpe-tokenizer
                 tok-encode-into-s32!)
        :tao3k/kontinuum/runtime/wavefront/gguf-mmap-store
        :tao3k/kontinuum/runtime/wavefront/device-program)

(export
  *mtl-graph-dsl-fault-count*
  mtl-graph-dsl-fault-count
  reset-mtl-graph-dsl-fault-count!
  %mtl-graph-dsl-record-fault-false!
  %mtl-graph-dsl-record-fault-empty-str!
  current-enable-thinking?
  *prefill-chunk-size*
  with-prefill-chunk-cap
  mg-meta-str mg-meta-u32 mg-meta-f32 mg-meta-u64-vec mg-has-tensor? mg-tensor-info
  mg-alloc-scratch! mg-alloc-decode-scratch! mg-alloc-state! mg-alloc-kv!
  mg-bind-w! mg-bind-w-opt! mg-bind-ple! mg-emit! mg-set-output! mg-copy-buf!
  %mg-utf8-flush! mg-tok-encode-list mg-parse-turns-wire
  spm-clean-effective-len mg-clean-spm-bytes
  +mtp-oopp-max-sync-cap+ +mtp-batched-prefill-sync-cap+
  mtp-effective-sync-cap mtp-oopp-final-lslot mtp-oopp-sync-len mtp-oopp-src-off)

(def *mtl-graph-dsl-fault-count* (make-atomic-fxbox 0))
(def (mtl-graph-dsl-fault-count) => :fixnum
  (atomic-fxbox-ref *mtl-graph-dsl-fault-count* (memory-order acquire)))
(def (reset-mtl-graph-dsl-fault-count!) => :void
  (atomic-fxbox-set! *mtl-graph-dsl-fault-count* 0 (memory-order release)) (void))
(def (%mtl-graph-dsl-record-fault-false! _e) => :boolean
  (atomic-fxbox-fetch-add! *mtl-graph-dsl-fault-count* 1 (memory-order relaxed)) #f)
(def (%mtl-graph-dsl-record-fault-empty-str! _e) => :string
  (atomic-fxbox-fetch-add! *mtl-graph-dsl-fault-count* 1 (memory-order relaxed)) "")

(def current-enable-thinking? (make-parameter #t))
(def *prefill-chunk-size* (make-parameter 2048))
(def (with-prefill-chunk-cap cap thunk)
  (parameterize ((*prefill-chunk-size* (max 1 (min 2048 cap)))) (thunk)))

(def (mg-meta-str store key (default-val ""))
  (gguf-mmap-store-meta-str store key default-val))

(def (mg-meta-u32 store key default-val)
  (gguf-mmap-store-meta-u32 store key default-val))

(def (mg-meta-f32 store key default-val)
  (gguf-mmap-store-meta-f32 store key default-val))

(def (mg-meta-u64-vec store key (max-n 64))
  (gguf-mmap-store-meta-u64-vec store key max-n))

(def (mg-has-tensor? store name)
  (gguf-mmap-store-has-tensor? store name))

(def (mg-tensor-info store name)
  ;; Returns #(ggml_type ne0 ne1 ne2 n_elems) or #f.
  (gguf-mmap-store-tensor-info store name))

(def (mg-alloc-scratch! g n-bytes)        (gpu-prog-alloc-buf! g n-bytes 0))
(def (mg-alloc-decode-scratch! g n-bytes) (gpu-prog-alloc-decode-buf! g n-bytes 0))
(def (mg-alloc-state! g n-bytes)          (gpu-prog-alloc-buf! g n-bytes 1))
(def (mg-alloc-kv! g n-bytes)             (gpu-prog-alloc-buf! g n-bytes 2))

(def (mg-bind-w! g name)
  (let ((id (gpu-prog-bind-weight! g name)))
    (when (< id 0) (error "mg-bind-w!: missing GGUF tensor" name))
    id))

(def (mg-bind-w-opt! g name) (gpu-prog-bind-weight! g name))

(def (mg-bind-ple! g name target-buf n-heads head-dim eos-id params-u64)
  (gpu-prog-bind-ple! g name target-buf n-heads head-dim eos-id params-u64))

(def (mg-emit! g op-kind bufs weights (u-params '()) (f-params '()))
  (let ((rc (gpu-prog-append-op! g op-kind bufs weights u-params f-params)))
    (unless (= rc 0) (error "mg-emit! failed" op-kind rc))
    rc))

(def (mg-set-output! g logits-buf out-tok-buf out-val-buf vocab-size)
  (gpu-prog-set-output! g logits-buf out-tok-buf out-val-buf vocab-size))

(def (mg-copy-buf! src-g src-buf src-off dst-g dst-buf dst-off n-bytes)
  (gpu-prog-copy-buf! src-g src-buf src-off dst-g dst-buf dst-off n-bytes))

;; -------------------------------------------------------------------------
;; Tokenizer & Wire Format Utilities (100% Scheme-owned)
;; -------------------------------------------------------------------------
;; Pure-Scheme streaming UTF-8 multi-byte prefix buffer flush.
(def (%mg-utf8-flush! (pend : :u8vector) (plen : :u32vector) (raw : :u8vector) (rlen : :fixnum) (is-eos : :fixnum) (out : :u8vector)) => :fixnum
  (let* ((pl (fxmin 7 (u32vector-ref plen 0))) (tot (fx+ pl rlen)) (cap (u8vector-length out)) (tmp (make-u8vector tot 0)))
    (let c1 ((i 0)) (when (fx< i pl) (u8vector-set! tmp i (u8vector-ref pend i)) (c1 (fx+ i 1))))
    (let c2 ((i 0)) (when (fx< i rlen) (u8vector-set! tmp (fx+ pl i) (u8vector-ref raw i)) (c2 (fx+ i 1))))
    (let* ((tail (if (fx= tot 0) 0 (utf8-trailing-incomplete-bytes tmp tot)))
           (emit (fxmin cap (fx- tot tail)))
           (keep (if (fx= is-eos 0) tail 0)))
      (let ce ((i 0)) (when (fx< i emit) (u8vector-set! out i (u8vector-ref tmp i)) (ce (fx+ i 1))))
      (let cp ((i 0)) (when (fx< i keep) (u8vector-set! pend i (u8vector-ref tmp (fx+ (fx- tot tail) i))) (cp (fx+ i 1))))
      (u32vector-set! plen 0 keep)
      emit)))

(def (mg-tok-encode-list tok text)
  (if (or (not (string? text)) (= (string-length text) 0)) '()
    (let* ((cap (max 64 (+ (* 4 (string-length text)) 32))) (buf (make-s32vector cap 0))
           (n (tok-encode-into-s32! tok text buf cap)))
      (if (<= n 0) '()
        (let lp ((i 0) (acc '())) (if (>= i n) (reverse acc) (lp (+ i 1) (cons (s32vector-ref buf i) acc))))))))

(def (mg-parse-turns-wire turns-wire)
  ;; Parses `\x01<role>\x02<content>...` into list of `(role . content)` pairs.
  (let ((len (string-length turns-wire)))
    (if (and (> len 0) (= (char->integer (string-ref turns-wire 0)) 1))
      (let lp ((i 0) (acc '()))
        (if (or (>= i len) (not (= (char->integer (string-ref turns-wire i)) 1)))
          (reverse acc)
          (let ((sep (let f ((j (+ i 1)))
                       (cond ((>= j len) #f)
                             ((= (char->integer (string-ref turns-wire j)) 2) j)
                             (else (f (+ j 1)))))))
            (if (not sep)
              (reverse acc)
              (let* ((role (substring turns-wire (+ i 1) sep))
                     (nxt  (let f ((j (+ sep 1)))
                             (cond ((>= j len) len)
                                   ((= (char->integer (string-ref turns-wire j)) 1) j)
                                   (else (f (+ j 1))))))
                     (content (substring turns-wire (+ sep 1) nxt)))
                (lp nxt (cons (cons role content) acc)))))))
      (list (cons "user" turns-wire)))))

;; Pure Lean-bound SentencePiece byte-clean length clamp (`EC-2`, `spmCleanEffectiveLen`):
;; guarantees every read index `i < eff-len` stays strictly `< (u8vector-length raw-u8)`
;; even when `tok-decode-piece-into-u8!` reports an untruncated piece length > buffer capacity.
(def (spm-clean-effective-len (raw-len : :fixnum) (buf-cap : :fixnum)) => :fixnum
  (fxmax 0 (fxmin raw-len (fxmax 0 buf-cap))))

(def (mg-clean-spm-bytes raw-u8 raw-len)
  ;; Decodes SentencePiece `<0xNN>` byte fallback via `Std.Ops` (`hex-decode-byte`) and maps U+2581 -> space.
  (let ((eff-len (spm-clean-effective-len raw-len (u8vector-length raw-u8))))
    (if (and (= eff-len 6)
             (= (u8vector-ref raw-u8 0) 60)  ;; '<'
             (= (u8vector-ref raw-u8 1) 48)  ;; '0'
             (= (u8vector-ref raw-u8 2) 120) ;; 'x'
             (= (u8vector-ref raw-u8 5) 62)) ;; '>'
      (let ((bv (with-catch %mtl-graph-dsl-record-fault-false!
                            (lambda ()
                              (hex-decode-byte
                                (string (integer->char (u8vector-ref raw-u8 3))
                                        (integer->char (u8vector-ref raw-u8 4)))
                                0)))))
        (if bv
          (values (u8vector bv) 1)
          (values raw-u8 eff-len)))
      (let ((out (make-u8vector eff-len 0)))
        (let lp ((i 0) (o 0))
          (cond
           ((>= i eff-len) (values out o))
           ((and (<= (+ i 3) eff-len)
                 (= (u8vector-ref raw-u8 i) #xE2)
                 (= (u8vector-ref raw-u8 (+ i 1)) #x96)
                 (= (u8vector-ref raw-u8 (+ i 2)) #x81))
            (u8vector-set! out o 32)
            (lp (+ i 3) (+ o 1)))
           (else
            (u8vector-set! out o (u8vector-ref raw-u8 i))
            (lp (+ i 1) (+ o 1)))))))))

;; -------------------------------------------------------------------------
;; Pure Lean-Bound OOPP-Aligned MTP Prefill Sync Window Laws
;; -------------------------------------------------------------------------
;; When `oopp-compacted? = #t`, `main-b-h4` holds strictly `[0 .. b-final - 1]` compacted
;; Layer-N rows; bounds sync to trailing `<= 32` contiguous tail rows ending at `b-final - 1`.
(def +mtp-oopp-max-sync-cap+ 32)
(def +mtp-batched-prefill-sync-cap+ 256)

;; Pure Lean-bound effective MTP prompt KV sync cap (`mtpEffectiveSyncCap`):
;; uncompacted prompts sync up to 256 tokens in <=4 batched CBs (`0` KV holes on ChatML!),
;; while compacted OOPP windows preserve the strict `<= 32` tail safety bound.
(def (mtp-effective-sync-cap (oopp-compacted? : :boolean)) => :fixnum
  (if oopp-compacted? +mtp-oopp-max-sync-cap+ +mtp-batched-prefill-sync-cap+))

(def (mtp-oopp-final-lslot (oopp-compacted? : :boolean) (last-cb : :fixnum) (b-final : :fixnum)) => :fixnum
  (let ((eff (if (and oopp-compacted? (fx> b-final 0) (fx<= b-final last-cb)) b-final last-cb)))
    (if (fx> eff 0) (fx- eff 1) 0)))

(def (mtp-oopp-sync-len (oopp-compacted? : :boolean) (mc : :fixnum)
                        (last-cb : :fixnum) (b-final : :fixnum) (max-cap : :fixnum := +mtp-oopp-max-sync-cap+)) => :fixnum
  (let ((lslot (mtp-oopp-final-lslot oopp-compacted? last-cb b-final)))
    (fxmax 0 (fxmin max-cap (fxmin mc lslot)))))

(def (mtp-oopp-src-off (oopp-compacted? : :boolean) (mc : :fixnum)
                       (last-cb : :fixnum) (b-final : :fixnum) (max-cap : :fixnum := +mtp-oopp-max-sync-cap+)) => :fixnum
  (fxmax 0 (fx- (mtp-oopp-final-lslot oopp-compacted? last-cb b-final)
                (mtp-oopp-sync-len oopp-compacted? mc last-cb b-final max-cap))))
