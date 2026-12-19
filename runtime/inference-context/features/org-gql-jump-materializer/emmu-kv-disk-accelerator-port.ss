;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/emmu-kv-disk-accelerator-port
;;;
;;; Constitutional Law 14 & Law 23 — Physically Isolated Disposable On-Disk
;;; `KONTSLB1` `EMUU-KV` Accelerator Port (`RemoteEmmuKvSlabPortCap.`) with
;;; Zero-Copy Streaming Framing & Header Pre-Rejection (`ZP-1a`, `ZP-1b`).
;;;
;;; Strictly decoupled from semantic `mrr-data` GraphAr sediment (`Theorems CP-3a/3b`):
;;;   - Keyed strictly by `SHA-256("EMMU-KV-SLAB-V1|" + model-digest + "|" + kv-dtype +
;;;     "|" + h-spine-hex + "|" + domain-id)` sharded under `<kv-root>/<h[0..1]>/<h>.kslab`;
;;;   - Framed with 64-byte `"KONTSLB1"` header + full-payload FIPS 180-4 SHA-256 digest;
;;;   - Streaming write writes 64-byte header + payload directly in `<= 4 MiB` chunks via
;;;     `host-storage-call-with-output-file` + `host-port-write-subu8vector!` (ZERO full-slab
;;;     frame copy!);
;;;   - Streaming read validates regular file (`lstat`), file byte size, and 64-byte header via
;;;     `streaming-kslab-admit-header` BEFORE allocating payload (`ZP-1b`, `0 B` allocation on
;;;     corrupt/symlink/truncated/oversized files!), then streams payload directly into ONE
;;;     `u8vector` in `<= 4 MiB` chunks with cooperative `cancel-pred` + `host-thread-yield!`
;;;     and verifies FIPS 180-4 SHA-256 in place (ZERO intermediate `subu8vector` copies!);
;;;   - Wiping `<kv-root>` deletes `0` bytes of semantic truth; cross-model restarts
;;;     guarantee `0%` stale `.kslab` hits.
;;;
;;; Invokes EXCLUSIVELY sanctioned Tier-1 capability ports — ZERO raw I/O, ZERO FFI,
;;; ZERO `eval`, ZERO raw `box`, ZERO silent catches.

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode u8-slice=?)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-file-info-type
                 host-storage-file-info
                 host-storage-file-size
                 host-storage-create-directory*
                 host-storage-call-with-input-file
                 host-storage-call-with-output-file
                 host-storage-rename-file
                 host-storage-delete-file
                 host-storage-directory-files)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-port-read-subu8vector!
                 host-port-write-subu8vector!)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 host-crypto-sha256)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-process-current-pid)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-yield!)
        :tao3k/kontinuum/std/contracts/epistemic-sediment-port-capability
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-sediment-lifecycle
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-lookahead-prefetch-policy)

(export
  PersistentEmmuKvSlabStore.
  emmu-kv-disk-accelerator-fault-count
  reset-emmu-kv-disk-accelerator-fault-count!
  emmu-kv-disk-accelerator-read-verified-cancellable
  make-persistent-emmu-kv-slab-port)

(def *emmu-kv-disk-accel-fault-count* (make-atomic-fxbox 0))
(def *emmu-kv-disk-accel-tmp-seq*     (make-atomic-fxbox 0))

(def (emmu-kv-disk-accelerator-fault-count) => :fixnum
  (atomic-fxbox-ref *emmu-kv-disk-accel-fault-count* (memory-order acquire)))

(def (reset-emmu-kv-disk-accelerator-fault-count!) => :void
  (atomic-fxbox-set! *emmu-kv-disk-accel-fault-count* 0 (memory-order release))
  (void))

(def (%kv-fault-false! _e) => :boolean
  (atomic-fxbox-fetch-add! *emmu-kv-disk-accel-fault-count* 1 (memory-order relaxed))
  #f)

(def (%kv-fault-empty! _e) => :list
  (atomic-fxbox-fetch-add! *emmu-kv-disk-accel-fault-count* 1 (memory-order relaxed))
  '())

(def (%kv-fault-void! _e) => :void
  (atomic-fxbox-fetch-add! *emmu-kv-disk-accel-fault-count* 1 (memory-order relaxed))
  (void))

(def +KSLAB-MAGIC+     (string->bytes "KONTSLB1"))
(def +KSLAB-HDR+       +kslab-hdr-bytes+)
(def +KSLAB-MAX-BYTES+ 2147483647) ;; 2 GiB safety ceiling per single slab

(def (%parent-dir (path : :string)) => :string
  (let lp ((i (fx- (string-length path) 1)))
    (cond
      ((fx<= i 0) ".")
      ((char=? (string-ref path i) #\/) (substring path 0 i))
      (else (lp (fx- i 1))))))

(def (%regular-file? (path : :string)) => :boolean
  (let ((fi (with-catch %kv-fault-false!
              (lambda () (host-storage-file-info path #f)))))
    (and fi (eq? (host-file-info-type fi) 'regular))))

(def (%unlink-quiet! (path : :string)) => :void
  (with-catch %kv-fault-void!
    (lambda () (host-storage-delete-file path) (void))))

(def (%put-u32-le! (buf : :u8vector) (off : :fixnum) (v : :fixnum)) => :void
  (u8vector-set! buf off        (fxand v #xFF))
  (u8vector-set! buf (fx+ off 1) (fxand (fxarithmetic-shift-right v 8) #xFF))
  (u8vector-set! buf (fx+ off 2) (fxand (fxarithmetic-shift-right v 16) #xFF))
  (u8vector-set! buf (fx+ off 3) (fxand (fxarithmetic-shift-right v 24) #xFF))
  (void))

(def (%get-u32-le (buf : :u8vector) (off : :fixnum)) => :fixnum
  (fxior (u8vector-ref buf off)
         (fxarithmetic-shift-left (u8vector-ref buf (fx+ off 1)) 8)
         (fxarithmetic-shift-left (u8vector-ref buf (fx+ off 2)) 16)
         (fxarithmetic-shift-left (u8vector-ref buf (fx+ off 3)) 24)))

(def (%kslab-key-hex (k : physical-emmu-kv-slab-key)) => :string
  (hex-encode
    (host-crypto-sha256
      (string->bytes
        (string-append
          "EMMU-KV-SLAB-V1|"
          (physical-emmu-kv-slab-key-model-digest k) "|"
          (physical-emmu-kv-slab-key-kv-dtype k) "|"
          (physical-emmu-kv-slab-key-h-spine-hex k) "|"
          (physical-emmu-kv-slab-key-domain-id k))))))

(def (%kslab-path (kv-root : :string) (khex : :string)) => :string
  (string-append kv-root "/" (substring khex 0 2) "/" khex ".kslab"))

;; Build ONLY the 64-byte `"KONTSLB1"` header (ZERO full-slab frame copy!).
(def (%build-kslab-header (payload : :u8vector))
  (let* ((plen (u8vector-length payload))
         (dg   (host-crypto-sha256 payload))
         (hdr  (make-u8vector +KSLAB-HDR+ 0)))
    (subu8vector-move! +KSLAB-MAGIC+ 0 8 hdr 0)
    (%put-u32-le! hdr 8 1)
    (%put-u32-le! hdr 12 plen)
    (subu8vector-move! dg 0 32 hdr 32)
    (values hdr (hex-encode dg))))

;; Zero-copy streaming atomic write: writes 64-byte header + payload directly in
;; `<= 4 MiB` chunks via sanctioned `host-storage-call-with-output-file` (`ZP-1a`).
(def (%atomic-write-kslab-streaming! (path : :string) (hdr : :u8vector) (payload : :u8vector)) => :boolean
  (let* ((dir  (let ((d (%parent-dir path))) (if (string=? d ".") #f d)))
         (seq  (atomic-fxbox-fetch-add! *emmu-kv-disk-accel-tmp-seq* 1 (memory-order relaxed)))
         (pid  (host-process-current-pid))
         (tmp  (string-append path ".tmp." (number->string pid) "." (number->string seq)))
         (plen (u8vector-length payload))
         (spec (list path: tmp char-encoding: 'ISO-8859-1)))
    (when dir
      (with-catch %kv-fault-void!
        (lambda () (host-storage-create-directory* dir) (void))))
    (let ((ok?
            (with-catch %kv-fault-false!
              (lambda ()
                (host-storage-call-with-output-file
                  spec
                  (lambda (op)
                    (let ((nh (host-port-write-subu8vector! hdr 0 +KSLAB-HDR+ op)))
                      (unless (fx= nh +KSLAB-HDR+)
                        (error "kontslb-streaming-write: short header write" nh)))
                    (let lp ((off 0))
                      (when (fx< off plen)
                        (let* ((end (fxmin plen (fx+ off +kslab-stream-chunk-cap+)))
                               (nw  (host-port-write-subu8vector! payload off end op)))
                          (unless (fx= nw (fx- end off))
                            (error "kontslb-streaming-write: short payload write" nw))
                          (lp end))))))
                (host-storage-rename-file tmp path)
                #t))))
      (unless ok? (%unlink-quiet! tmp))
      ok?)))

(def (%read-exact-chunk! (buf : :u8vector) (start : :fixnum) (end : :fixnum) ip) => :boolean
  (let lp ((pos start))
    (if (fx>= pos end)
      #t
      (let ((n (host-port-read-subu8vector! buf pos end ip)))
        (if (fx<= n 0)
          #f
          (lp (fx+ pos n)))))))

;; Zero-copy streaming read with 64-byte header pre-rejection BEFORE payload
;; allocation (`ZP-1b`), `<= 4 MiB` chunked cooperative cancellation (`cancel-pred`),
;; and in-place FIPS 180-4 SHA-256 verification (ZERO `subu8vector` copies!).
;; Returns:
;;   - verified payload `:u8vector` on success,
;;   - `'cancelled` if `(cancel-pred)` triggered mid-stream,
;;   - `'header-prereject` if 64-byte header or regular-file check failed (`0 B` payload alloc),
;;   - `#f` on missing file, truncated read, or SHA-256 mismatch.
(def (%read-kslab-streaming-verified
       (path : :string)
       cancel-pred
       yield-between-chunks?: (yield? : :boolean := #f)
       max-slab-bytes:        (max-slab : :integer := +KSLAB-MAX-BYTES+))
  (let ((reg? (%regular-file? path)))
    (if (not reg?)
      #f
      (let ((fsz (with-catch %kv-fault-false! (lambda () (host-storage-file-size path)))))
        (if (not (integer? fsz))
          #f
          (with-catch %kv-fault-false!
            (lambda ()
              (host-storage-call-with-input-file
                (list path: path char-encoding: 'ISO-8859-1)
                (lambda (ip)
                  (let* ((hdr (make-u8vector +KSLAB-HDR+ 0))
                         (h-ok? (%read-exact-chunk! hdr 0 +KSLAB-HDR+ ip)))
                    (if (not h-ok?)
                      'header-prereject
                      (let* ((ver   (%get-u32-le hdr 8))
                             (plen  (%get-u32-le hdr 12))
                             (mag?  (u8-slice=? hdr 0 +KSLAB-MAGIC+ 0 8))
                             (probe (make-stream-kslab-header-probe
                                      #t mag? ver (:- fsz :integer) plen max-slab))
                             (dec   (streaming-kslab-admit-header
                                      StreamingKontslbCodecPolicy. probe)))
                        (if (not (stream-kslab-header-decision-admit? dec))
                          'header-prereject
                          (let* ((chunk (stream-kslab-header-decision-chunk-bytes dec))
                                 (pay   (make-u8vector plen 0)))
                            (let lp ((off 0))
                              (cond
                                ((and cancel-pred (cancel-pred))
                                 'cancelled)
                                ((fx>= off plen)
                                 (if (and cancel-pred (cancel-pred))
                                   'cancelled
                                   (let ((dg (host-crypto-sha256 pay)))
                                     (and (u8-slice=? hdr 32 dg 0 32) pay))))
                                (else
                                 (let ((end (fxmin plen (fx+ off chunk))))
                                   (if (not (%read-exact-chunk! pay off end ip))
                                     #f
                                     (begin
                                       (when yield? (host-thread-yield!))
                                       (lp end)))))))))))))))))))))

;; Direct cancellable streaming read helper for Law 23 background lookahead prefetch workers!
(def (emmu-kv-disk-accelerator-read-verified-cancellable
       (kv-root : :string)
       (k : physical-emmu-kv-slab-key)
       cancel-pred
       yield-between-chunks?: (yield? : :boolean := #t)
       max-slab-bytes:        (max-slab : :integer := +KSLAB-MAX-BYTES+))
  (let* ((khex (%kslab-key-hex k))
         (path (%kslab-path kv-root khex)))
    (%read-kslab-streaming-verified
      path cancel-pred
      yield-between-chunks?: yield?
      max-slab-bytes: max-slab)))

(def (make-persistent-emmu-kv-slab-port
       (kv-root : :string)
       port-id: (pid : :symbol := 'persistent-emmu-kv-slab-disk-port)
       max-entries: (max-entries : :fixnum := 64))
  (let ((lru-box     (make-atomic-box '()))
        (clock-b     (make-atomic-fxbox 0))
        (hits-b      (make-atomic-fxbox 0))
        (misses-b    (make-atomic-fxbox 0))
        (evicts-b    (make-atomic-fxbox 0))
        (prerej-b    (make-atomic-fxbox 0))
        (cancels-b   (make-atomic-fxbox 0)))
    (def (cas-lru! fn)
      (let lp ()
        (let* ((old (atomic-box-ref lru-box (memory-order acquire)))
               (nxt (fn old)))
          (if (eq? (atomic-box-compare-and-swap! lru-box old nxt (memory-order acquire-release)) old)
            nxt
            (lp)))))
    (def (alist-del xs k)
      (let lp ((r xs) (acc '()))
        (cond
          ((null? r) (reverse acc))
          ((string=? (caar r) k) (lp (cdr r) acc))
          (else (lp (cdr r) (cons (car r) acc))))))
    (let* ((put-fn
             (lambda (k payload-u8)
               (let-values (((hdr dig) (%build-kslab-header payload-u8)))
                 (let* ((khex (%kslab-key-hex k))
                        (path (%kslab-path kv-root khex))
                        (tick (atomic-fxbox-fetch-add! clock-b 1 (memory-order relaxed))))
                   (if (not (%atomic-write-kslab-streaming! path hdr payload-u8))
                     #f
                     (begin
                       (cas-lru!
                         (lambda (cur)
                           (let ((upd (cons (cons khex tick) (alist-del cur khex))))
                             (if (fx<= (length upd) (fxmax 1 max-entries))
                               upd
                               (let lp ((xs upd) (bk #f) (bt 999999999))
                                 (if (null? xs)
                                   (begin
                                     (when bk
                                       (%unlink-quiet! (%kslab-path kv-root bk))
                                       (atomic-fxbox-fetch-add! evicts-b 1 (memory-order relaxed)))
                                     (if bk (alist-del upd bk) upd))
                                   (if (fx< (cdar xs) bt)
                                     (lp (cdr xs) (caar xs) (cdar xs))
                                     (lp (cdr xs) bk bt))))))))
                       dig))))))
           (get-fn
             (lambda (k)
               (let* ((khex (%kslab-key-hex k))
                      (res  (%read-kslab-streaming-verified (%kslab-path kv-root khex) #f)))
                 (cond
                   ((u8vector? res)
                    (atomic-fxbox-fetch-add! hits-b 1 (memory-order relaxed))
                    res)
                   ((eq? res 'header-prereject)
                    (atomic-fxbox-fetch-add! prerej-b 1 (memory-order relaxed))
                    (atomic-fxbox-fetch-add! misses-b 1 (memory-order relaxed))
                    #f)
                   ((eq? res 'cancelled)
                    (atomic-fxbox-fetch-add! cancels-b 1 (memory-order relaxed))
                    #f)
                   (else
                    (atomic-fxbox-fetch-add! misses-b 1 (memory-order relaxed))
                    #f)))))
           (evict-fn
             (lambda (k-or-all)
               (if (eq? k-or-all 'all)
                 (let ((subdirs (with-catch %kv-fault-empty!
                                  (lambda () (host-storage-directory-files kv-root))))
                       (n 0))
                   (for-each
                     (lambda (sd)
                       (let* ((sp (string-append kv-root "/" sd))
                              (fs (with-catch %kv-fault-empty!
                                    (lambda () (host-storage-directory-files sp)))))
                         (for-each
                           (lambda (fn)
                             (%unlink-quiet! (string-append sp "/" fn))
                             (set! n (fx+ n 1)))
                           fs)))
                     subdirs)
                   (atomic-box-swap! lru-box '() (memory-order acquire-release))
                   (atomic-fxbox-fetch-add! evicts-b n (memory-order relaxed))
                   n)
                 (let ((khex (%kslab-key-hex k-or-all)))
                   (%unlink-quiet! (%kslab-path kv-root khex))
                   (cas-lru! (lambda (cur) (alist-del cur khex)))
                   (atomic-fxbox-fetch-add! evicts-b 1 (memory-order relaxed))
                   1))))
           (stats-fn
             (lambda ()
               (list (cons 'entries           (length (atomic-box-ref lru-box (memory-order acquire))))
                     (cons 'hits              (atomic-fxbox-ref hits-b (memory-order acquire)))
                     (cons 'misses            (atomic-fxbox-ref misses-b (memory-order acquire)))
                     (cons 'evicts            (atomic-fxbox-ref evicts-b (memory-order acquire)))
                     (cons 'header-prerejects (atomic-fxbox-ref prerej-b (memory-order acquire)))
                     (cons 'cancellations     (atomic-fxbox-ref cancels-b (memory-order acquire)))
                     (cons 'kv-root           kv-root)))))
      (make-remote-emmu-kv-slab-port-capability pid put-fn get-fn evict-fn stats-fn))))

(.def PersistentEmmuKvSlabStore.
  feature-name:                    'law14-law23-streaming-persistent-disposable-emmu-kv-slab-store
  magic:                           "KONTSLB1"
  model-digest-fenced?:            #t
  zero-semantic-authority?:        #t
  streaming-zero-copy-framing?:    #t
  header-prereject-before-alloc?:  #t
  read-verified-cancellable:       emmu-kv-disk-accelerator-read-verified-cancellable
  make-port:                       make-persistent-emmu-kv-slab-port)
