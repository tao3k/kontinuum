;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/kv-disk-store/cot-span-sidecar
;;; Module:    Runtime.Residency
;;;
;;; Domain-Fenced Atomic Disk CoT Span Sidecar (`DISK-SPAN-1`):
;;;   Persists archived/retracted `<think>` `(start . end)` spans alongside
;;;   persistent KV prefix blocks under `<root-dir>/cot-spans/<hex16>.spans`
;;;   keyed by FNV-64 over `(dom-key, tok-u32[0..prefix-len))`.
;;;   Writes atomically via temp-file + POSIX rename with magic header + FNV-64
;;;   integrity checksum. Fails closed (`'corrupt`) on any truncated, malformed,
;;;   non-monotonic, or checksum-mismatched sidecar so cold hydration NEVER
;;;   resurrects retracted `<think>` KV slabs as active attention keys.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/hash-ops +fnv64-offset+ +fnv64-prime+))

(export
  kv-disk-cot-span-key-hash
  kv-disk-cot-span-path
  kv-disk-persist-cot-spans!
  kv-disk-load-cot-spans
  kv-disk-cot-span-metrics-hash
  reset-kv-disk-cot-span-metrics!)

(declare (block) (standard-bindings) (extended-bindings))

(def +cot-span-magic+ "KONT-COT-SPANS-V1")
(def +fnv64-mask+ #xffffffffffffffff)

(def *cot-span-persists*        (make-atomic-fxbox 0))
(def *cot-span-restores*        (make-atomic-fxbox 0))
(def *cot-span-corrupt-rejects* (make-atomic-fxbox 0))
(def *cot-span-tmp-seq*         (make-atomic-fxbox 0))

(def (%fnv64-mix-byte h b)
  (bitwise-and (* (bitwise-xor h (fxand b 255)) +fnv64-prime+) +fnv64-mask+))

(def (%fnv64-mix-string h s)
  (let ((n (string-length s)))
    (let lp ((i 0) (acc h))
      (if (fx>= i n)
        acc
        (lp (fx+ i 1) (%fnv64-mix-byte acc (char->integer (string-ref s i))))))))

(def (%fnv64-mix-u32 h v)
  (let* ((h1 (%fnv64-mix-byte h (bitwise-and v 255)))
         (h2 (%fnv64-mix-byte h1 (bitwise-and (arithmetic-shift v -8) 255)))
         (h3 (%fnv64-mix-byte h2 (bitwise-and (arithmetic-shift v -16) 255))))
    (%fnv64-mix-byte h3 (bitwise-and (arithmetic-shift v -24) 255))))

(def (%u64->hex16 h)
  (let* ((s (number->string (bitwise-and h +fnv64-mask+) 16))
         (pad (fxmax 0 (fx- 16 (string-length s)))))
    (if (fx= pad 0) s (string-append (make-string pad #\0) s))))

;; Computes domain-fenced FNV-64 key over `(dom-key, tok-u32[0..prefix-len))`.
(def (kv-disk-cot-span-key-hash (dom-key : :string)
                                (tok-u32 : :u32vector)
                                (prefix-len : :fixnum)) => :integer
  (let* ((lim (fxmin (fxmax 0 prefix-len) (u32vector-length tok-u32)))
         (h0 (%fnv64-mix-u32 (%fnv64-mix-string +fnv64-offset+ dom-key) lim)))
    (let lp ((i 0) (acc h0))
      (if (fx>= i lim)
        acc
        (lp (fx+ i 1) (%fnv64-mix-u32 acc (u32vector-ref tok-u32 i)))))))

(def (kv-disk-cot-span-path (root-dir : :string)
                            (dom-key : :string)
                            (tok-u32 : :u32vector)
                            (prefix-len : :fixnum)) => :string
  (string-append root-dir "/cot-spans/"
                 (%u64->hex16 (kv-disk-cot-span-key-hash dom-key tok-u32 prefix-len))
                 ".spans"))

(def (%spans-checksum dom-key prefix-len spans)
  (let ((h0 (%fnv64-mix-u32 (%fnv64-mix-string +fnv64-offset+ dom-key) prefix-len)))
    (let lp ((xs spans) (acc h0))
      (if (null? xs)
        acc
        (let* ((sp (car xs))
               (s  (:- (car sp) :fixnum))
               (e  (:- (cdr sp) :fixnum)))
          (lp (cdr xs) (%fnv64-mix-u32 (%fnv64-mix-u32 acc s) e)))))))

;; Filters and validates sorted non-overlapping spans contained within `[0 .. prefix-len]`.
(def (%clip-valid-spans spans prefix-len)
  (let lp ((xs spans) (prev-end 0) (acc '()))
    (if (null? xs)
      (reverse acc)
      (let ((sp (car xs)))
        (if (and (pair? sp) (fixnum? (car sp)) (fixnum? (cdr sp)))
          (let ((s (:- (car sp) :fixnum))
                (e (:- (cdr sp) :fixnum)))
            (if (and (fx>= s prev-end) (fx< s e) (fx<= e prefix-len))
              (lp (cdr xs) e (cons (cons s e) acc))
              (lp (cdr xs) prev-end acc)))
          (lp (cdr xs) prev-end acc))))))

;; Atomically persists archived `<think>` spans alongside Tier-3 KV blocks.
;; Returns the number of persisted spans (`0` when no spans lie within `prefix-len`).
(def (kv-disk-persist-cot-spans! (root-dir : :string)
                                 (dom-key : :string)
                                 (tok-u32 : :u32vector)
                                 (prefix-len : :fixnum)
                                 (spans : :list)) => :fixnum
  (let ((clipped (%clip-valid-spans spans prefix-len)))
    (if (or (null? clipped) (fx<= prefix-len 0) (fx= (string-length root-dir) 0))
      0
      (with-catch
        (lambda (_e) 0)
        (lambda ()
          (let* ((dir (string-append root-dir "/cot-spans"))
                 (path (kv-disk-cot-span-path root-dir dom-key tok-u32 prefix-len))
                 (tmp  (string-append path ".tmp."
                                      (number->string
                                        (atomic-fxbox-fetch-add! *cot-span-tmp-seq* 1 (memory-order relaxed)))))
                 (chk  (%u64->hex16 (%spans-checksum dom-key prefix-len clipped))))
            (create-directory* dir)
            (call-with-output-file tmp
              (lambda (port)
                (write (list +cot-span-magic+ prefix-len (length clipped) chk clipped) port)
                (newline port)))
            (rename-file tmp path)
            (atomic-fxbox-fetch-add! *cot-span-persists* 1 (memory-order relaxed))
            (length clipped)))))))

;; Loads & verifies archived `<think>` spans for `(dom-key, tok-u32[0..prefix-len))`.
;; Returns:
;;   - `'()` when no sidecar file exists (clean non-`<think>` prefix),
;;   - non-empty `((s . e) ...)` list when verified valid,
;;   - `'corrupt` (fail-closed!) when file exists but is truncated, malformed,
;;     domain-mismatched, non-monotonic, or checksum-tampered.
(def (kv-disk-load-cot-spans (root-dir : :string)
                             (dom-key : :string)
                             (tok-u32 : :u32vector)
                             (prefix-len : :fixnum))
  (let ((path (kv-disk-cot-span-path root-dir dom-key tok-u32 prefix-len)))
    (if (or (fx<= prefix-len 0) (not (file-exists? path)))
      '()
      (with-catch
        (lambda (_e)
          (atomic-fxbox-fetch-add! *cot-span-corrupt-rejects* 1 (memory-order relaxed))
          'corrupt)
        (lambda ()
          (let ((datum (call-with-input-file path read)))
            (if (not (and (list? datum) (fx= (length datum) 5)))
              (begin
                (atomic-fxbox-fetch-add! *cot-span-corrupt-rejects* 1 (memory-order relaxed))
                'corrupt)
              (let* ((magic (list-ref datum 0))
                     (plen  (list-ref datum 1))
                     (cnt   (list-ref datum 2))
                     (chk   (list-ref datum 3))
                     (raw   (list-ref datum 4)))
                (if (not (and (string? magic) (string=? magic +cot-span-magic+)
                              (fixnum? plen) (fx= (:- plen :fixnum) prefix-len)
                              (fixnum? cnt) (fx> (:- cnt :fixnum) 0)
                              (string? chk)
                              (list? raw)
                              (fx= (length raw) (:- cnt :fixnum))))
                  (begin
                    (atomic-fxbox-fetch-add! *cot-span-corrupt-rejects* 1 (memory-order relaxed))
                    'corrupt)
                  (let ((clipped (%clip-valid-spans raw prefix-len)))
                    (if (and (fx= (length clipped) (:- cnt :fixnum))
                             (string=? chk (%u64->hex16 (%spans-checksum dom-key prefix-len clipped))))
                      (begin
                        (atomic-fxbox-fetch-add! *cot-span-restores* 1 (memory-order relaxed))
                        clipped)
                      (begin
                        (atomic-fxbox-fetch-add! *cot-span-corrupt-rejects* 1 (memory-order relaxed))
                        'corrupt))))))))))))

(def (kv-disk-cot-span-metrics-hash)
  (hash ("persists" (atomic-fxbox-ref *cot-span-persists* (memory-order acquire)))
        ("restores" (atomic-fxbox-ref *cot-span-restores* (memory-order acquire)))
        ("corrupt_rejects" (atomic-fxbox-ref *cot-span-corrupt-rejects* (memory-order acquire)))))

(def (reset-kv-disk-cot-span-metrics!) => :void
  (atomic-fxbox-set! *cot-span-persists* 0 (memory-order release))
  (atomic-fxbox-set! *cot-span-restores* 0 (memory-order release))
  (atomic-fxbox-set! *cot-span-corrupt-rejects* 0 (memory-order release))
  (void))
