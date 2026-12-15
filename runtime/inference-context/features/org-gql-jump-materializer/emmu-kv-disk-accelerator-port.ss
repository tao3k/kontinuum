;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/emmu-kv-disk-accelerator-port
;;;
;;; Constitutional Law 14 — Physically Isolated Disposable On-Disk `KONTSLB1`
;;; `EMUU-KV` Accelerator Port (`RemoteEmmuKvSlabPortCap.`).
;;;
;;; Strictly decoupled from semantic `mrr-data` GraphAr sediment (`Theorems CP-3a/3b`):
;;;   - Keyed strictly by `SHA-256("EMMU-KV-SLAB-V1|" + model-digest + "|" + kv-dtype +
;;;     "|" + h-spine-hex + "|" + domain-id)` sharded under `<kv-root>/<h[0..1]>/<h>.kslab`;
;;;   - Framed with 64-byte `"KONTSLB1"` header + full-payload FIPS 180-4 SHA-256 digest;
;;;   - Rejects symlinks / non-regular files via `lstat` (`host-storage-file-info path #f`);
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
                 host-storage-create-directory*
                 host-storage-write-file-u8vector
                 host-storage-read-file-u8vector
                 host-storage-rename-file
                 host-storage-delete-file
                 host-storage-directory-files)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 host-crypto-sha256)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-process-current-pid)
        :tao3k/kontinuum/std/contracts/epistemic-sediment-port-capability
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-sediment-lifecycle)

(export
  PersistentEmmuKvSlabStore.
  emmu-kv-disk-accelerator-fault-count
  reset-emmu-kv-disk-accelerator-fault-count!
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

(def +KSLAB-MAGIC+ (string->bytes "KONTSLB1"))
(def +KSLAB-HDR+   64)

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

(def (%read-regular-u8 (path : :string))
  (if (not (%regular-file? path))
    #f
    (with-catch %kv-fault-false!
      (lambda () (host-storage-read-file-u8vector path)))))

(def (%unlink-quiet! (path : :string)) => :void
  (with-catch %kv-fault-void!
    (lambda () (host-storage-delete-file path) (void))))

(def (%atomic-write-u8! (path : :string) (u8 : :u8vector)) => :boolean
  (let* ((dir (let ((d (%parent-dir path))) (if (string=? d ".") #f d)))
         (seq (atomic-fxbox-fetch-add! *emmu-kv-disk-accel-tmp-seq* 1 (memory-order relaxed)))
         (pid (host-process-current-pid))
         (tmp (string-append path ".tmp." (number->string pid) "." (number->string seq))))
    (when dir
      (with-catch %kv-fault-void!
        (lambda () (host-storage-create-directory* dir) (void))))
    (let ((ok?
            (with-catch %kv-fault-false!
              (lambda ()
                (host-storage-write-file-u8vector tmp u8)
                (host-storage-rename-file tmp path)
                #t))))
      (unless ok? (%unlink-quiet! tmp))
      ok?)))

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

(def (%encode-kslab (payload : :u8vector))
  (let* ((plen (u8vector-length payload))
         (dg   (host-crypto-sha256 payload))
         (buf  (make-u8vector (fx+ +KSLAB-HDR+ plen) 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i 8))
      (u8vector-set! buf i (u8vector-ref +KSLAB-MAGIC+ i)))
    (%put-u32-le! buf 8 1)
    (%put-u32-le! buf 12 plen)
    (do ((i 0 (fx+ i 1))) ((fx>= i 32))
      (u8vector-set! buf (fx+ 32 i) (u8vector-ref dg i)))
    (do ((i 0 (fx+ i 1))) ((fx>= i plen))
      (u8vector-set! buf (fx+ +KSLAB-HDR+ i) (u8vector-ref payload i)))
    (values buf (hex-encode dg))))

(def (%decode-kslab-verified (raw : :u8vector))
  (if (or (not (u8vector? raw)) (fx< (u8vector-length raw) +KSLAB-HDR+))
    #f
    (let ((plen (%get-u32-le raw 12)))
      (if (not (and (u8-slice=? raw 0 +KSLAB-MAGIC+ 0 8)
                    (fx= (%get-u32-le raw 8) 1)
                    (fx= (u8vector-length raw) (fx+ +KSLAB-HDR+ plen))))
        #f
        (let* ((pay (subu8vector raw +KSLAB-HDR+ (u8vector-length raw)))
               (dg  (host-crypto-sha256 pay)))
          (and (u8-slice=? raw 32 dg 0 32) pay))))))

(def (make-persistent-emmu-kv-slab-port
       (kv-root : :string)
       port-id: (pid : :symbol := 'persistent-emmu-kv-slab-disk-port)
       max-entries: (max-entries : :fixnum := 64))
  (let ((lru-box  (make-atomic-box '()))
        (clock-b  (make-atomic-fxbox 0))
        (hits-b   (make-atomic-fxbox 0))
        (misses-b (make-atomic-fxbox 0))
        (evicts-b (make-atomic-fxbox 0)))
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
               (let-values (((frame dig) (%encode-kslab payload-u8)))
                 (let* ((khex (%kslab-key-hex k))
                        (path (%kslab-path kv-root khex))
                        (tick (atomic-fxbox-fetch-add! clock-b 1 (memory-order relaxed))))
                   (if (not (%atomic-write-u8! path frame))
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
                      (raw  (%read-regular-u8 (%kslab-path kv-root khex)))
                      (pay  (and (u8vector? raw) (%decode-kslab-verified raw))))
                 (if (u8vector? pay)
                   (begin
                     (atomic-fxbox-fetch-add! hits-b 1 (memory-order relaxed))
                     pay)
                   (begin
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
               (list (cons 'entries (length (atomic-box-ref lru-box (memory-order acquire))))
                     (cons 'hits    (atomic-fxbox-ref hits-b (memory-order acquire)))
                     (cons 'misses  (atomic-fxbox-ref misses-b (memory-order acquire)))
                     (cons 'evicts  (atomic-fxbox-ref evicts-b (memory-order acquire)))))))
      (make-remote-emmu-kv-slab-port-capability pid put-fn get-fn evict-fn stats-fn))))

(.def PersistentEmmuKvSlabStore.
  feature-name:                  'law14-persistent-disposable-emmu-kv-slab-store
  magic:                         "KONTSLB1"
  model-digest-fenced?:          #t
  zero-semantic-authority?:      #t
  make-port:                     make-persistent-emmu-kv-slab-port)
