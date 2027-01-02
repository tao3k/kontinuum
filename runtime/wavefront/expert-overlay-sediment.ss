;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Signed Persistent Base-Core & Lineage Sediment Store, FNV-1a Model/Tenant
;;; Digests & Fail-Closed Sediment Codec (`runtime/wavefront/expert-overlay-sediment.ss`).

(import :std/sync/atomic
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-error-port)
        :tao3k/kontinuum/std/lease/expert-base-core-and-ascent-policy)

(export
  expert-fnv64-string
  expert-model-identity-digest
  expert-sediment-file-admissible?
  expert-overlay-loader-fault-count
  expert-sediment-save!
  expert-sediment-load
  expert-decode-layer-top-lists!)

(declare (block) (standard-bindings) (extended-bindings))

(def +expert-overlay-loader-faults+ (make-atomic-fxbox 0))

(def (expert-overlay-loader-fault-count) => :fixnum
  (atomic-fxbox-ref +expert-overlay-loader-faults+ (memory-order acquire)))

(def (%record-sediment-fault! (label : :string) e) => :void
  (atomic-fxbox-fetch-add! +expert-overlay-loader-faults+ 1 (memory-order acquire-release))
  (display (string-append "[expert-overlay-loader] " label " fault: ") (host-console-error-port))
  (display-exception e (host-console-error-port))
  (void))

;; Deterministic FNV-1a 64-bit string hash for tenant & model-digest isolation.
(def (expert-fnv64-string (s : :string)) => :integer
  (let* ((bv (string->utf8 s)) (n (u8vector-length bv)))
    (let lp ((i 0) (h #xcbf29ce484222325))
      (if (fx>= i n) h
        (lp (fx+ i 1)
            (bitwise-and (* (bitwise-xor h (u8vector-ref bv i)) #x100000001b3)
                         #xffffffffffffffff))))))

;; Worktree-invariant canonical model identity digest (`worktree_invariant_model_digest_sound`):
;; hashes `(basename(path), file-size)` via `HostStorageCap.` across worktrees & relative/abs paths.
(def (expert-model-identity-digest (gguf-path : :string)) => :integer
  (let* ((len (string-length gguf-path))
         (sl  (let lp ((i (fx- len 1)))
                (cond ((fx< i 0) -1)
                      ((char=? (string-ref gguf-path i) #\/) i)
                      (else (lp (fx- i 1))))))
         (base (if (fx>= sl 0) (substring gguf-path (fx+ sl 1) len) gguf-path))
         (sz   (with-catch (lambda (_) 0)
                 (lambda ()
                   (let ((v (host-storage-file-size gguf-path)))
                     (if (integer? v) v 0))))))
    (expert-fnv64-string (if (> sz 0) (string-append base ":" (number->string sz)) base))))

(def (%path-dirname (p : :string)) => :string
  (let ((n (string-length p)))
    (let lp ((i (fx- n 1)))
      (cond ((fx< i 0) ".")
            ((char=? (string-ref p i) #\/) (if (fx= i 0) "/" (substring p 0 i)))
            (else (lp (fx- i 1)))))))

;; Save compact signed Top-K Base-Core or Lineage sediment via `HostStorageCap.`.
;; `payload` is a list of `(kind scope turns-recorded layer-topk-lists)`.
(def (expert-sediment-save!
       (path : :string)
       (model-digest : :integer)
       (n-layers : :fixnum)
       (n-experts : :fixnum)
       (is-base-core? : :boolean)
       (tenant-hash : :integer)
       (corpus-epoch : :fixnum)
       (active-branch : :fixnum)
       (payload : :list)) => :boolean
  (if (or (fx<= (string-length path) 0) (= model-digest 0) (fx<= n-layers 0) (fx<= n-experts 0))
    #f
    (with-catch
      (lambda (e) (%record-sediment-fault! "sediment-save" e) #f)
      (lambda ()
        (let ((dir (%path-dirname path)))
          (when (and (fx> (string-length dir) 0) (not (string=? dir ".")))
            (host-storage-create-directory* dir)))
        (host-storage-call-with-output-file
          path
          (lambda (port)
            (write (list 'kont-nd11-sediment
                         +nd11-sediment-schema-ver+
                         model-digest n-layers n-experts
                         is-base-core? tenant-hash corpus-epoch active-branch
                         payload)
                   port)
            (newline port)))
        #t))))

;; Fail-closed load of signed Base-Core or Lineage sediment via `HostStorageCap.`.
;; Returns `(values ok? payload)`.
(def (expert-sediment-load
       (path : :string)
       (req-model-digest : :integer)
       (req-layers : :fixnum)
       (req-experts : :fixnum)
       (expect-base-core? : :boolean)
       (req-tenant-hash : :integer)
       (live-epoch : :fixnum)
       (req-branch : :fixnum))
  (if (or (fx<= (string-length path) 0) (not (host-storage-file-exists? path)))
    (values #f '())
    (with-catch
      (lambda (e) (%record-sediment-fault! "sediment-load" e) (values #f '()))
      (lambda ()
        (let ((raw (host-storage-call-with-input-file path (lambda (p) (read p)))))
          (if (and (list? raw) (fx= (length raw) 10) (eq? (car raw) 'kont-nd11-sediment))
            (let ((f-ver   (list-ref raw 1))
                  (f-mdig  (list-ref raw 2))
                  (f-nl    (list-ref raw 3))
                  (f-ne    (list-ref raw 4))
                  (f-base? (list-ref raw 5))
                  (f-ten   (list-ref raw 6))
                  (f-ep    (list-ref raw 7))
                  (f-br    (list-ref raw 8))
                  (f-pay   (list-ref raw 9)))
              (if (and (fixnum? f-ver) (integer? f-mdig) (fixnum? f-nl) (fixnum? f-ne)
                       (boolean? f-base?) (eq? f-base? expect-base-core?)
                       (integer? f-ten) (fixnum? f-ep) (fixnum? f-br) (list? f-pay)
                       (nd11-sediment-load-admissible?
                         (:- f-ver :fixnum) f-mdig req-model-digest
                         (:- f-nl :fixnum) req-layers
                         (:- f-ne :fixnum) req-experts
                         f-base? f-ten req-tenant-hash
                         (:- f-ep :fixnum) live-epoch
                         (:- f-br :fixnum) req-branch))
                (values #t (:- f-pay :list))
                (values #f '())))
            (values #f '())))))))

(def (expert-sediment-file-admissible? (path : :string) (req-mdig : :integer)
                                       (nl : :fixnum) (ne : :fixnum) (base? : :boolean)) => :boolean
  (let-values (((ok? _pay) (expert-sediment-load path req-mdig nl ne base? 0 0 0))) ok?))

(def (expert-decode-layer-top-lists! (vecs : :vector) (ltops : :list)
                                     (n-layers : :fixnum) (n-experts : :fixnum)) => :void
  (let lp ((ls ltops) (li 0))
    (when (and (pair? ls) (fx< li n-layers))
      (let ((sv (:- (vector-ref vecs li) :s32vector)))
        (for-each
          (lambda (pr)
            (when (and (pair? pr) (fixnum? (car pr)) (fixnum? (cdr pr)))
              (let ((eid (:- (car pr) :fixnum)) (sc (:- (cdr pr) :fixnum)))
                (when (and (fx>= eid 0) (fx< eid n-experts) (fx> sc 0))
                  (s32vector-set! sv eid (fxmin 65535 sc))))))
          (:- (car ls) :list)))
      (lp (cdr ls) (fx+ li 1))))
  (void))
