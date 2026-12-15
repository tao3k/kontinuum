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

(import :std/sync/atomic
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
  bpe-snapshot-cache-try-load
  bpe-snapshot-cache-save!
  bpe-snapshot-cache-fault-count
  reset-bpe-snapshot-cache-fault-count!)

(def +kbpe-header-bytes+ 32)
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

(def (%cache-file-path norm-path)
  (let* ((h (fxand (fnv32-string norm-path) +u31-mask+))
         (hex (number->string h 16)))
    (host-storage-path-expand (string-append "tok-" hex ".kbpe") (%cache-dir-path))))

(def (bpe-snapshot-cache-try-load norm-path)
  (let ((cpath (%cache-file-path norm-path)))
    (and (host-storage-file-exists? cpath)
         (with-catch
           %bpe-snapshot-cache-record-fault!
           (lambda ()
             (let-values (((src-sz src-mt) (%source-meta norm-path)))
               (let* ((raw (host-storage-read-file-u8vector cpath))
                      (n   (and (u8vector? raw) (##u8vector-length raw))))
                 (and n
                      (fx>= n +kbpe-header-bytes+)
                      (let* ((mag     (:- (u8-ref-u32-le raw 0) :fixnum))
                             (ver     (:- (u8-ref-u32-le raw 4) :fixnum))
                             (st-sz   (:- (u8-ref-u32-le raw 8) :fixnum))
                             (st-mt   (:- (u8-ref-u32-le raw 12) :fixnum))
                             (plen    (:- (u8-ref-u32-le raw 16) :fixnum))
                             (st-ck   (:- (u8-ref-u32-le raw 20) :fixnum))
                             (st-dig  (:- (u8-ref-u32-le raw 24) :fixnum))
                             (exp-dig (fxand (fnv32-string norm-path) +u31-mask+)))
                        (and (fx> plen 0)
                             (fx= (fx+ +kbpe-header-bytes+ plen) n)
                             (let ((comp-ck (fxand (fnv32-u8-slice raw +kbpe-header-bytes+ plen) +u31-mask+)))
                               (and (artifact-cache-entry-admissible?
                                      mag ver src-sz src-mt st-sz st-mt st-ck comp-ck
                                      (fx= st-dig exp-dig))
                                    (let ((payload (make-u8vector plen 0)))
                                      (subu8vector-move! raw +kbpe-header-bytes+ n payload 0)
                                      (let ((obj (u8vector->object payload)))
                                        (and (vector? obj)
                                             (fx= (vector-length obj) 19)
                                             obj)))))))))))))))

(def (bpe-snapshot-cache-save! norm-path fields-vec)
  (when (and (string? norm-path) (vector? fields-vec) (fx= (vector-length fields-vec) 19))
    (with-catch
      %bpe-snapshot-cache-record-fault!
      (lambda ()
        (let-values (((src-sz src-mt) (%source-meta norm-path)))
          (when (and (fx> src-sz 0) (fx>= src-mt 0))
            (let* ((cdir    (%cache-dir-path))
                   (_       (host-storage-create-directory* cdir))
                   (cpath   (%cache-file-path norm-path))
                   (tmp     (string-append cpath "." (number->string (inexact->exact (floor (host-clock-now-ms)))) ".tmp"))
                   (payload (object->u8vector fields-vec))
                   (plen    (##u8vector-length payload))
                   (tot     (fx+ +kbpe-header-bytes+ plen))
                   (out     (make-u8vector tot 0))
                   (ck      (fxand (fnv32-u8-slice payload 0 plen) +u31-mask+))
                   (dig     (fxand (fnv32-string norm-path) +u31-mask+)))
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
              #t))))))
  (void))
