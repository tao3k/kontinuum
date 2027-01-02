;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Fail-Closed Checksum-Validated Binary Snapshot Cache for HuggingFace
;;; `tokenizer.json` BPE Tables (`runtime/inference-engine/bpe-snapshot-cache.ss`).
;;;
;;; Eliminates ~9.3s pure-Scheme JSON + 750K-probe BPE table construction on
;;; repeated boots while strictly enforcing `artifact-cache-entry-admissible?`
;;; (`std/algorithms/cold-boot-and-mmap-prefill-policy.ss`): any magic, version,
;;; source size, source mtime, checksum, or canonical-path digest drift rejects
;;; the snapshot and falls back cleanly to full JSON parsing.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object .def .cc object? force-object)
        (only-in :clan/poo/type Record Exactly element?)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops
                 fnv32-string fnv32-u8-slice)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-put-u32-le! u8-ref-u32-le)
        (only-in :tao3k/kontinuum/std/algorithms/cold-boot-and-mmap-prefill-policy
                 +artifact-cache-magic+
                 +artifact-cache-version+
                 artifact-cache-entry-admissible?)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-ms
                 host-storage-create-directory*
                 host-storage-delete-file
                 host-storage-file-exists?
                 host-storage-file-info
                 host-file-info-size
                 host-file-info-mtime-s
                 host-storage-path-expand
                 host-storage-read-file-u8vector
                 host-storage-rename-file
                 host-storage-write-file-u8vector)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-process-current-directory)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-cache-subpath))

(export
  +kbpe-header-bytes+
  +kbpe-fields-arity+
  +kbpe-max-payload-bytes+
  bpe-snapshot-header-admissible?
  bpe-snapshot-cache-try-load
  bpe-snapshot-cache-save!
  bpe-snapshot-cache-fault-count
  reset-bpe-snapshot-cache-fault-count!
  BpeSnapshotCacheContract
  BpeSnapshotCacheContract.
  bpe-snapshot-cache-sealed?)

(def +kbpe-header-bytes+ 32)
(def +kbpe-fields-arity+ 19)
(def +kbpe-max-payload-bytes+ 268435456) ;; 256 MiB fail-closed cap
(def +u31-mask+ #x7FFFFFFF)

(def *bpe-snapshot-cache-faults* (make-atomic-fxbox 0))
(def (bpe-snapshot-cache-fault-count) => :fixnum
  (atomic-fxbox-ref *bpe-snapshot-cache-faults* (memory-order acquire)))
(def (reset-bpe-snapshot-cache-fault-count!) => :void
  (atomic-fxbox-set! *bpe-snapshot-cache-faults* 0 (memory-order release))
  (void))
(def (%bpe-snapshot-cache-record-fault! _e)
  (atomic-fxbox-fetch-add! *bpe-snapshot-cache-faults* 1 (memory-order relaxed))
  #f)

(def (%u31 x) => :fixnum
  (if (integer? x) (:- (bitwise-and (inexact->exact (floor x)) +u31-mask+) :fixnum) 0))

(def (%source-meta path)
  (with-catch
    (lambda (e) (%bpe-snapshot-cache-record-fault! e) (values 0 -1))
    (lambda ()
      (let* ((fi (host-storage-file-info path))
             (sz (%u31 (host-file-info-size fi)))
             (mt (%u31 (host-file-info-mtime-s fi))))
        (values sz mt)))))

(def (%cache-dir-path)
  (host-storage-path-expand (host-cache-subpath "bpe-snapshots")
                            (host-process-current-directory)))

(def (%path-u31-digest norm-path) => :fixnum
  (fxand (fnv32-string norm-path) +u31-mask+))

(def (%cache-file-path-from-digest dig)
  (host-storage-path-expand
    (string-append "tok-" (number->string dig 16) ".kbpe")
    (%cache-dir-path)))

;; Cheap O(1) header pre-gate executed BEFORE multi-MB FNV-32 payload scan
;; or `u8vector->object` deserialization.
(def (bpe-snapshot-header-admissible? mag ver src-sz src-mt st-sz st-mt
                                      plen total-len st-dig exp-dig) => :boolean
  (if (and (fixnum? mag) (fx= mag +artifact-cache-magic+)
           (fixnum? ver) (fx= ver +artifact-cache-version+)
           (fixnum? src-sz) (fx> src-sz 0)
           (fixnum? src-mt) (fx>= src-mt 0)
           (fixnum? st-sz) (fx= st-sz src-sz)
           (fixnum? st-mt) (fx= st-mt src-mt)
           (fixnum? plen) (fx> plen 0) (fx<= plen +kbpe-max-payload-bytes+)
           (fixnum? total-len) (fx= (fx+ +kbpe-header-bytes+ plen) total-len)
           (fixnum? st-dig) (fixnum? exp-dig) (fx= st-dig exp-dig))
    #t #f))

(def (bpe-snapshot-cache-try-load norm-path)
  (and (string? norm-path)
       (fx> (string-length norm-path) 0)
       (let* ((exp-dig (%path-u31-digest norm-path))
              (cpath   (%cache-file-path-from-digest exp-dig)))
         (and (host-storage-file-exists? cpath)
              (with-catch
                %bpe-snapshot-cache-record-fault!
                (lambda ()
                  (let-values (((src-sz src-mt) (%source-meta norm-path)))
                    (and (fx> src-sz 0)
                         (fx>= src-mt 0)
                         (let* ((raw (host-storage-read-file-u8vector cpath))
                                (n   (and (u8vector? raw) (##u8vector-length raw))))
                           (and n
                                (fx>= n +kbpe-header-bytes+)
                                (let* ((mag    (:- (u8-ref-u32-le raw 0) :fixnum))
                                       (ver    (:- (u8-ref-u32-le raw 4) :fixnum))
                                       (st-sz  (:- (u8-ref-u32-le raw 8) :fixnum))
                                       (st-mt  (:- (u8-ref-u32-le raw 12) :fixnum))
                                       (plen   (:- (u8-ref-u32-le raw 16) :fixnum))
                                       (st-ck  (:- (u8-ref-u32-le raw 20) :fixnum))
                                       (st-dig (:- (u8-ref-u32-le raw 24) :fixnum)))
                                  ;; Fail-closed O(1) header check before multi-MB FNV-32 scan
                                  (and (bpe-snapshot-header-admissible?
                                         mag ver src-sz src-mt st-sz st-mt
                                         plen n st-dig exp-dig)
                                       (let ((comp-ck (fxand (fnv32-u8-slice raw +kbpe-header-bytes+ plen) +u31-mask+)))
                                         (and (artifact-cache-entry-admissible?
                                                mag ver src-sz src-mt st-sz st-mt st-ck comp-ck #t)
                                              (let ((payload (make-u8vector plen 0)))
                                                (subu8vector-move! raw +kbpe-header-bytes+ n payload 0)
                                                (let ((obj (u8vector->object payload)))
                                                  (and (vector? obj)
                                                       (fx= (vector-length obj) +kbpe-fields-arity+)
                                                       obj)))))))))))))))))

(def (bpe-snapshot-cache-save! norm-path fields-vec)
  (when (and (string? norm-path) (fx> (string-length norm-path) 0)
             (vector? fields-vec) (fx= (vector-length fields-vec) +kbpe-fields-arity+))
    (with-catch
      %bpe-snapshot-cache-record-fault!
      (lambda ()
        (let-values (((src-sz src-mt) (%source-meta norm-path)))
          (when (and (fx> src-sz 0) (fx>= src-mt 0))
            (let* ((dig     (%path-u31-digest norm-path))
                   (cdir    (%cache-dir-path))
                   (_       (host-storage-create-directory* cdir))
                   (cpath   (%cache-file-path-from-digest dig))
                   (tmp     (string-append cpath "." (number->string (inexact->exact (floor (host-clock-now-ms)))) ".tmp"))
                   (payload (object->u8vector fields-vec))
                   (plen    (##u8vector-length payload)))
              (when (and (fx> plen 0) (fx<= plen +kbpe-max-payload-bytes+))
                (let* ((tot (fx+ +kbpe-header-bytes+ plen))
                       (out (make-u8vector tot 0))
                       (ck  (fxand (fnv32-u8-slice payload 0 plen) +u31-mask+)))
                  (u8-put-u32-le! out 0  +artifact-cache-magic+)
                  (u8-put-u32-le! out 4  +artifact-cache-version+)
                  (u8-put-u32-le! out 8  src-sz)
                  (u8-put-u32-le! out 12 src-mt)
                  (u8-put-u32-le! out 16 plen)
                  (u8-put-u32-le! out 20 ck)
                  (u8-put-u32-le! out 24 dig)
                  (u8-put-u32-le! out 28 0)
                  (subu8vector-move! payload 0 plen out +kbpe-header-bytes+)
                  (host-storage-write-file-u8vector tmp out)
                  (with-catch
                    (lambda (e)
                      (%bpe-snapshot-cache-record-fault! e)
                      (when (host-storage-file-exists? tmp)
                        (with-catch %bpe-snapshot-cache-record-fault! (lambda () (host-storage-delete-file tmp)))))
                    (lambda ()
                      (host-storage-rename-file tmp cpath)))
                  #t))))))))
  (void))

;; ============================================================================
;; Sealed POO Governance Contract
;; ============================================================================

(def BpeSnapshotCacheContract
  (.cc (Record authority-module: [(Exactly 'runtime/inference-engine/bpe-snapshot-cache)]
               header-bytes: [(Exactly 32)]
               fields-arity: [(Exactly 19)]
               max-payload-bytes: [(Exactly 268435456)]
               header-prefilter-before-fnv?: [(Exactly #t)]
               single-path-digest?: [(Exactly #t)])
       identity: 'runtime/inference-engine/bpe-snapshot-cache-contract
       sealed: #t))

(.def BpeSnapshotCacheContract.
  authority-module: 'runtime/inference-engine/bpe-snapshot-cache
  header-bytes: 32
  fields-arity: 19
  max-payload-bytes: 268435456
  header-prefilter-before-fnv?: #t
  single-path-digest?: #t)

(def *bpe-snapshot-cache-sealed*
  (begin
    (force-object BpeSnapshotCacheContract)
    (force-object BpeSnapshotCacheContract.)
    (if (and (object? BpeSnapshotCacheContract.)
             (element? BpeSnapshotCacheContract BpeSnapshotCacheContract.))
      #t #f)))

(def (bpe-snapshot-cache-sealed?) => :boolean
  *bpe-snapshot-cache-sealed*)
