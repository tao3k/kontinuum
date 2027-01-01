;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/peft-adapter-manifest
;;;
;;; Candidate-Indexed Sparse Vocab-Head LoRA Executor, Atomic File Writer,
;;; Fault Counters & Tamper-Evident FNV-64 Sealed Hibernation Manifest
;;; (`runtime/residency/peft-adapter-manifest.ss`).

(import :std/encoding/json
        :std/sync/atomic
        :clan/poo/object
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-u8vector)
        :tao3k/kontinuum/runtime/residency/quantized-delta-strata
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-call-with-output-file
                 host-storage-delete-file
                 host-storage-file-exists?
                 host-storage-read-file-string
                 host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid))

(export
  fnv64-string
  %sort-by
  %peft-json-read-opts
  %peft-write-atomic!
  %peft-adapter-bundle-record-fault-mv-io-err!
  peft-adapter-bundle-tmp-cleanup-fault-count
  reset-peft-adapter-bundle-tmp-cleanup-fault-count!
  peft-adapter-bundle-fault-count
  reset-peft-adapter-bundle-fault-count!
  apply-sparse-vocab-delta-row-f32!
  apply-composed-sparse-vocab-deltas-row-f32!
  apply-composed-sparse-vocab-deltas-batch-f32!
  seal-peft-bundle-manifest
  verify-peft-bundle-manifest
  save-sealed-peft-manifest!
  load-and-verify-sealed-peft-manifest)

(def *peft-adapter-bundle-fault-count* (make-atomic-fxbox 0))
(def (peft-adapter-bundle-fault-count) => :fixnum
  (atomic-fxbox-ref *peft-adapter-bundle-fault-count* (memory-order acquire)))
(def (reset-peft-adapter-bundle-fault-count!) => :void
  (atomic-fxbox-set! *peft-adapter-bundle-fault-count* 0 (memory-order release)) (void))
(def (%peft-adapter-bundle-record-fault-mv-io-err! _e)
  (atomic-fxbox-fetch-add! *peft-adapter-bundle-fault-count* 1 (memory-order relaxed))
  (values #f 'io-or-parse-error))

(def %peft-atomic-seq-b (make-atomic-fxbox 0))
(def %peft-bundle-tmp-cleanup-faults (make-atomic-fxbox 0))
(def (peft-adapter-bundle-tmp-cleanup-fault-count) => :fixnum
  (atomic-fxbox-ref %peft-bundle-tmp-cleanup-faults (memory-order acquire)))
(def (reset-peft-adapter-bundle-tmp-cleanup-fault-count!) => :void
  (atomic-fxbox-set! %peft-bundle-tmp-cleanup-faults 0 (memory-order release)) (void))

(def (%sort-by (xs : :list) (less? : :procedure)) => :list
  (let lp ((rest xs) (acc '()))
    (if (null? rest)
      acc
      (let ((x (car rest)))
        (lp (cdr rest)
            (let ins ((ys acc))
              (cond ((null? ys) (list x))
                    ((less? x (car ys)) (cons x ys))
                    (else (cons (car ys) (ins (cdr ys)))))))))))

(def %peft-json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

;; Deterministic 64-bit FNV-1a string hash (delegated to `Std.Ops`).
(def (fnv64-string (s : :string)) => :integer
  (:- (fnv64-u8vector (string->bytes s)) :integer))

(def (%peft-write-atomic! (path : :string) writer) => :void
  (let* ((seq (fx+ 1 (atomic-fxbox-fetch-add! %peft-atomic-seq-b 1 'acquire-release)))
         (tmp (string-append path ".peft." (number->string (host-process-current-pid)) "."
                             (number->string seq) ".tmp"))
         (renamed? #f))
    (try
      (host-storage-call-with-output-file (list path: tmp create: 'maybe truncate: #t)
        (lambda (p)
          (writer p)
          (force-output p)))
      (host-storage-rename-file tmp path)
      (set! renamed? #t)
      (finally
        (unless renamed?
          (with-catch
            (lambda (_e)
              (atomic-fxbox-fetch-add! %peft-bundle-tmp-cleanup-faults 1 (memory-order relaxed))
              (void))
            (lambda () (when (host-storage-file-exists? tmp) (host-storage-delete-file tmp)))))))))

;; Candidate-indexed sparse `lm_head` LoRA residual update (`ADR-0093` x `ADR-0099`):
;;   out-cand[row-idx, i] += scale * dot(B[cand-ids[i], 0..r), A * x[row-idx, 0..d_in))
;; Evaluates STRICTLY on the `|C|` active DFA/speculative candidates (ZERO `[B, V]` allocation!).
;; Strictly `0-ULP` no-op when `scale == 0.0`.
(def (apply-sparse-vocab-delta-row-f32! delta (x-f32 : :f32vector)
                                        (cand-ids : :u32vector) (cand-count : :fixnum)
                                        (out-cand-f32 : :f32vector) (row-idx : :fixnum))
  (let ((sc (.@ delta scale-f32))
        (af (.@ delta a-f32))
        (bf (.@ delta b-f32)))
    (when (and af bf (not (fl= sc 0.0)))
      (let* ((r    (:- (.@ delta rank) :fixnum))
             (din  (:- (.@ delta d-in) :fixnum))
             (dout (:- (.@ delta d-out) :fixnum))
             (xoff (fx* row-idx din))
             (ooff (fx* row-idx cand-count))
             (tmp  (make-f32vector r 0.0)))
        ;; Stage 1: tmp = A * x[row] in O(r * d_in)
        (let lp-k ((k 0))
          (when (fx< k r)
            (let ((aoff (fx* k din)))
              (let lp-j ((j 0) (acc 0.0))
                (if (fx>= j din)
                  (f32vector-set! tmp k acc)
                  (lp-j (fx+ j 1)
                        (fl+ acc (fl* (f32vector-ref af (fx+ aoff j))
                                      (f32vector-ref x-f32 (fx+ xoff j))))))))
            (lp-k (fx+ k 1))))
        ;; Stage 2: sparse gather strictly over `cand-ids[0..cand-count)` in O(|C| * r)
        (let lp-c ((ci 0))
          (when (fx< ci cand-count)
            (let ((vid (u32vector-ref cand-ids ci)))
              (unless (and (>= vid 0) (< vid dout))
                (error "apply-sparse-vocab-delta-row-f32!: candidate id out of range" vid dout))
              (let ((boff (fx* vid r)))
                (let lp-k ((k 0) (acc 0.0))
                  (if (fx>= k r)
                    (let ((oi (fx+ ooff ci)))
                      (f32vector-set! out-cand-f32 oi
                                      (fl+ (f32vector-ref out-cand-f32 oi) (fl* sc acc))))
                    (lp-k (fx+ k 1)
                          (fl+ acc (fl* (f32vector-ref bf (fx+ boff k))
                                        (f32vector-ref tmp k))))))))
            (lp-c (fx+ ci 1))))))))

(def (apply-composed-sparse-vocab-deltas-row-f32! (strata : :list) (x-f32 : :f32vector)
                                                  (cand-ids : :u32vector) (cand-count : :fixnum)
                                                  (out-cand-f32 : :f32vector) (row-idx : :fixnum))
  (for-each
    (lambda (d) (apply-sparse-vocab-delta-row-f32! d x-f32 cand-ids cand-count out-cand-f32 row-idx))
    (dedupe-c4-delta-strata strata)))

(def (apply-composed-sparse-vocab-deltas-batch-f32! (strata : :list) (x-f32 : :f32vector)
                                                    (cand-ids : :u32vector) (cand-count : :fixnum)
                                                    (out-cand-f32 : :f32vector) (batch : :fixnum))
  (let ((ded (dedupe-c4-delta-strata strata)))
    (let lp ((b 0))
      (when (fx< b batch)
        (for-each
          (lambda (d) (apply-sparse-vocab-delta-row-f32! d x-f32 cand-ids cand-count out-cand-f32 b))
          ded)
        (lp (fx+ b 1))))))

;; Portable tamper-evident FNV-64 sealed manifest for zero-RAM worker hibernation.
(def (%canonical-manifest-payload m) => :string
  (let* ((bid   (or (hash-get m "bundle_id") ""))
         (dtag  (or (hash-get m "domain_tag") 0))
         (bank  (or (hash-get m "active_bank") 0))
         (epoch (or (hash-get m "epoch") 0))
         (tnorm (or (hash-get m "total_norm_bps") 0))
         (items (or (hash-get m "deltas") '()))
         (parts (map (lambda (e)
                       (string-append
                         (or (hash-get e "id") "") "|"
                         (or (hash-get e "role") "") "|"
                         (or (hash-get e "dtype") "") "|"
                         (number->string (or (hash-get e "layer") -1)) "|"
                         (or (hash-get e "target_module") "") "|"
                         (number->string (or (hash-get e "rank") 0)) "|"
                         (number->string (or (hash-get e "d_in") 0)) "|"
                         (number->string (or (hash-get e "d_out") 0)) "|"
                         (number->string (or (hash-get e "scale_bps") 0)) "|"
                         (number->string (or (hash-get e "norm_bps") 0))))
                     items)))
    (apply string-append
           (append (list "v1|" bid "|"
                         (number->string dtag) "|"
                         (number->string bank) "|"
                         (number->string epoch) "|"
                         (number->string tnorm))
                   (map (lambda (s) (string-append ";" s)) parts)))))

(def (seal-peft-bundle-manifest bundle (epoch : :integer := 0))
  (let* ((ds (%sort-by (.call bundle .all-deltas)
                   (lambda (a b) (string<? (symbol->string (.@ a id))
                                           (symbol->string (.@ b id))))))
         (items (map (lambda (d)
                       (hash ("id"            (symbol->string (.@ d id)))
                             ("role"          (symbol->string (.@ d role)))
                             ("dtype"         (symbol->string (.@ d dtype)))
                             ("layer"         (.@ d layer))
                             ("target_module" (symbol->string (.@ d target-module)))
                             ("rank"          (.@ d rank))
                             ("d_in"          (.@ d d-in))
                             ("d_out"         (.@ d d-out))
                             ("scale_bps"     (.@ d scale-bps))
                             ("norm_bps"      (.@ d norm-bps))))
                     ds))
         (m (let ((h (make-hash-table)))
              (hash-put! h "schema" "kontinuum.peft-bundle-seal.v1")
              (hash-put! h "bundle_id" (symbol->string (.@ bundle bundle-id)))
              (hash-put! h "domain_tag" (.@ bundle domain-tag))
              (hash-put! h "active_bank" (.@ bundle active-bank))
              (hash-put! h "epoch" epoch)
              (hash-put! h "total_norm_bps" (.@ bundle total-norm-bps))
              (hash-put! h "deltas" items)
              h))
         (dig (number->string (fnv64-string (%canonical-manifest-payload m)) 16)))
    (hash-put! m "fnv64_seal" dig)
    m))

(def %peft-manifest-top-keys
  '("active_bank" "bundle_id" "deltas" "domain_tag" "epoch" "fnv64_seal" "schema" "total_norm_bps"))

(def %peft-manifest-delta-keys
  '("d_in" "d_out" "dtype" "id" "layer" "norm_bps" "rank" "role" "scale_bps" "target_module"))

(def (%peft-exact-keys? h allowed)
  (and (hash-table? h)
       (fx= (hash-length h) (length allowed))
       (let lp ((ks (hash-keys h)))
         (cond ((null? ks) #t)
               ((member (car ks) allowed) (lp (cdr ks)))
               (else #f)))))

(def (%peft-valid-delta-entry? e)
  (and (%peft-exact-keys? e %peft-manifest-delta-keys)
       (string? (hash-get e "id")) (string? (hash-get e "role"))
       (string? (hash-get e "dtype")) (string? (hash-get e "target_module"))
       (exact-integer? (hash-get e "layer"))
       (exact-integer? (hash-get e "rank")) (> (hash-get e "rank") 0)
       (exact-integer? (hash-get e "d_in")) (> (hash-get e "d_in") 0)
       (exact-integer? (hash-get e "d_out")) (> (hash-get e "d_out") 0)
       (exact-integer? (hash-get e "scale_bps")) (>= (hash-get e "scale_bps") 0)
       (exact-integer? (hash-get e "norm_bps")) (>= (hash-get e "norm_bps") 0)))

(def (%peft-canonical-delta-json e) => :string
  (string-append
    "{\"d_in\":" (number->string (hash-get e "d_in"))
    ",\"d_out\":" (number->string (hash-get e "d_out"))
    ",\"dtype\":" (json->string (hash-get e "dtype"))
    ",\"id\":" (json->string (hash-get e "id"))
    ",\"layer\":" (number->string (hash-get e "layer"))
    ",\"norm_bps\":" (number->string (hash-get e "norm_bps"))
    ",\"rank\":" (number->string (hash-get e "rank"))
    ",\"role\":" (json->string (hash-get e "role"))
    ",\"scale_bps\":" (number->string (hash-get e "scale_bps"))
    ",\"target_module\":" (json->string (hash-get e "target_module")) "}"))

(def (%peft-canonical-manifest-json m) => :string
  (let* ((ds (hash-get m "deltas"))
         (dstr (let lp ((xs ds) (first? #t) (acc '()))
                 (if (null? xs)
                   (apply string-append (reverse acc))
                   (lp (cdr xs) #f
                       (cons (string-append (if first? "" ",") (%peft-canonical-delta-json (car xs)))
                             acc))))))
    (string-append
      "{\"active_bank\":" (number->string (hash-get m "active_bank"))
      ",\"bundle_id\":" (json->string (hash-get m "bundle_id"))
      ",\"deltas\":[" dstr "]"
      ",\"domain_tag\":" (number->string (hash-get m "domain_tag"))
      ",\"epoch\":" (number->string (hash-get m "epoch"))
      ",\"fnv64_seal\":" (json->string (hash-get m "fnv64_seal"))
      ",\"schema\":" (json->string (hash-get m "schema"))
      ",\"total_norm_bps\":" (number->string (hash-get m "total_norm_bps")) "}")))

(def (verify-peft-bundle-manifest m)
  (if (not (hash-table? m))
    (values #f 'invalid-manifest)
    (let ((sch  (hash-get m "schema"))
          (seal (hash-get m "fnv64_seal")))
      (cond
       ((not (equal? sch "kontinuum.peft-bundle-seal.v1"))
        (values #f 'invalid-schema))
       ((not (string? seal))
        (values #f 'missing-seal))
       ((not (%peft-exact-keys? m %peft-manifest-top-keys))
        (values #f 'unexpected-key))
       ((not (and (string? (hash-get m "bundle_id"))
                  (exact-integer? (hash-get m "domain_tag")) (> (hash-get m "domain_tag") 0)
                  (exact-integer? (hash-get m "active_bank")) (>= (hash-get m "active_bank") 0)
                  (exact-integer? (hash-get m "epoch")) (>= (hash-get m "epoch") 0)
                  (exact-integer? (hash-get m "total_norm_bps")) (>= (hash-get m "total_norm_bps") 0)
                  (list? (hash-get m "deltas"))
                  (andmap %peft-valid-delta-entry? (hash-get m "deltas"))
                  (= (hash-get m "total_norm_bps")
                     (let lp ((xs (hash-get m "deltas")) (s 0))
                       (if (null? xs) s (lp (cdr xs) (+ s (hash-get (car xs) "norm_bps"))))))))
        (values #f 'invalid-manifest))
       (else
        (let ((exp (number->string (fnv64-string (%canonical-manifest-payload m)) 16)))
          (if (equal? seal exp)
            (values #t m)
            (values #f 'seal-mismatch))))))))

(def (save-sealed-peft-manifest! (path : :string) bundle (epoch : :integer := 0))
  (let* ((m   (seal-peft-bundle-manifest bundle epoch))
         (raw (%peft-canonical-manifest-json m)))
    (%peft-write-atomic! path (lambda (p) (display raw p)))
    m))

(def (load-and-verify-sealed-peft-manifest (path : :string))
  (with-catch
    %peft-adapter-bundle-record-fault-mv-io-err!
    (lambda ()
      (let* ((raw (host-storage-read-file-string path))
             (m   (string->json raw %peft-json-read-opts)))
        (let-values (((ok? res) (verify-peft-bundle-manifest m)))
          (if (not ok?)
            (values #f res)
            (if (string=? raw (%peft-canonical-manifest-json m))
              (values #t m)
              (values #f 'seal-mismatch))))))))
