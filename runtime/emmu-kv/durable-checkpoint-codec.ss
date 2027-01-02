;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Gerbil-Scheme Hexagonal Codec, FIPS 180-4 SHA-256 Sealing (`:std/crypto/digest`
;;; & `:std/encoding/hex`), Dual-Slot A/B Recovery Arbitration & Poison-Proof
;;; Rotation Guard for ADR-0132 (fully De-C'd in ADR-0156).
;;;
;;; Strictly ZERO `csrc/ffi-*` imports, ZERO custom C, ZERO OpenSSL linkage on
;;; `kontinuum`, `continuation-frame-opaque? = #f`.

(import :std/encoding/json
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode hex-decode-fixed u8-ct-equal?)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-put-u32-le! u8-put-u64-le! u8-ref-u64-le ascii-string->u8)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s host-file-info-size host-file-info-type host-storage-call-with-input-file host-storage-call-with-output-file host-storage-create-directory* host-storage-delete-file host-storage-file-exists? host-storage-file-info host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability host-crypto-sha256))

(def *durable-checkpoint-codec-fault-count* (make-atomic-fxbox 0))
(def (durable-checkpoint-codec-fault-count) (atomic-fxbox-ref *durable-checkpoint-codec-fault-count* (memory-order acquire)))
(def (reset-durable-checkpoint-codec-fault-count!) (atomic-fxbox-set! *durable-checkpoint-codec-fault-count* 0 (memory-order release)) (void))
(def (%durable-checkpoint-codec-record-fault-false! _e) (atomic-fxbox-fetch-add! *durable-checkpoint-codec-fault-count* 1 (memory-order relaxed)) #f)

(export +dsc-cap-all+
        +dsc-format-tag+
        +dsc-default-ttl-ms+
        DurableCheckpointRecord
        DurableCheckpointRecord?
        make-DurableCheckpointRecord
        DurableCheckpointRecord-session-id
        DurableCheckpointRecord-tenant-domain
        DurableCheckpointRecord-session-key-hash
        DurableCheckpointRecord-epoch-gen
        DurableCheckpointRecord-total-tokens
        DurableCheckpointRecord-committed-seq
        DurableCheckpointRecord-chunk-tokens
        DurableCheckpointRecord-slot-bytes
        DurableCheckpointRecord-created-ms
        DurableCheckpointRecord-ttl-ms
        DurableCheckpointRecord-quarantine-latched?
        DurableCheckpointRecord-audit-exact?
        DurableCheckpointRecord-geometry-digest
        DurableCheckpointRecord-seal-hex
        durable-streaming-checkpoint-caps
        emmu-has-durable-streaming-checkpoint?
        compute-dsc-geometry-digest
        compute-dsc-session-key-hash
        seal-durable-checkpoint-record
        dsc-validate-structural?
        dsc-ct-eq-u8?
        dsc-check-rotation-pure
        dsc-verify-and-plan-recovery-pure
        dsc-now-ms
        dsc-exact-nonneg-int?
        dsc-u64-safe
        dsc-safe-filename-key
        dsc-ensure-dir!
        dsc-read-file-string
        dsc-write-atomic-string!
        dsc-decode-slot-status
        dsc-decode-origin
        dsc-decode-recovery-status
        dsc-decode-rotation-action
        dsc-record->params-u64
        dsc-record->json-string
        dsc-parse-checkpoint-json
        dsc-json-key-known?
        dsc-codec-sealed?
        durable-checkpoint-codec-fault-count reset-durable-checkpoint-codec-fault-count!)

(declare (block) (standard-bindings) (extended-bindings))

(def +dsc-cap-all+        31)
(def +dsc-format-tag+     "kontinuum-durable-stream-checkpoint")
(def +dsc-default-ttl-ms+ 300000)
(def +dsc-magic+          #x4B445343)
(def +dsc-schema-version+ 1)
(def +dsc-max-total-toks+ 65536)
(def +dsc-max-chunk-toks+ 256)
(def +dsc-u32-max+        4294967295)
(def +dsc-u64-max+        18446744073709551615)

(def +dsc-domain-tag+
  (u8vector-append (string->utf8 "KONT_DSC_STREAM_CKPT_V1") (u8vector 0)))
(def +dsc-domain-tag-len+ (u8vector-length +dsc-domain-tag+))
(def +dsc-geom-tag+ (string->utf8 "KONT_DSC_GEOM_V1_TAG"))
(def +dsc-geom-tag-len+ (u8vector-length +dsc-geom-tag+))
(def +dsc-sess-tag+ (string->utf8 "KONT_DSC_SESS_V1_TAG"))
(def +dsc-sess-tag-len+ (u8vector-length +dsc-sess-tag+))

(def +dsc-slot-status-lut+
  '#(valid absent corrupt tampered invalid-schema tenant-mismatch geometry-mismatch expired))
(def +dsc-origin-lut+ '#(none primary previous))
(def +dsc-recovery-status-lut+
  '#(ok tenant-denied expired geometry-mismatch both-rejected cursor-conflict))
(def +dsc-rotation-action-lut+
  '#(skip-absent promote skip-poisoned))

(def %dsc-json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(defstruct DurableCheckpointRecord
  (session-id tenant-domain session-key-hash epoch-gen total-tokens
   committed-seq chunk-tokens slot-bytes created-ms ttl-ms
   quarantine-latched? audit-exact? geometry-digest seal-hex)
  final: #t)

(def (dsc-now-ms)
  (inexact->exact (floor (* (host-clock-now-s) 1000.0))))

(def (dsc-exact-nonneg-int? x)
  (and (integer? x) (exact? x) (>= x 0)))

(def (%u32-safe x)
  (if (dsc-exact-nonneg-int? x) (min x +dsc-u32-max+) 0))

(def (dsc-u64-safe x)
  (if (dsc-exact-nonneg-int? x) (min x +dsc-u64-max+) 0))

(def (%put-le32! buf off v) (u8-put-u32-le! buf off v))
(def (%put-le64! buf off v) (u8-put-u64-le! buf off v))
(def (%load-le64 u)         (u8-ref-u64-le u 0))
(def (%str->ascii-u8 s)     (ascii-string->u8 s))

(def (%hex->u8-32 s) (hex-decode-fixed s 32))

;; Constant-time 32-byte digest comparison (delegated to `Std.Ops`).
(def (dsc-ct-eq-u8? a b) (u8-ct-equal? a b 32))

(def (dsc-safe-filename-key sid)
  (unless (string? sid)
    (error "dsc-safe-filename-key: expected string" sid))
  (let* ((n (string-length sid))
         (out (make-string n)))
    (let lp ((i 0))
      (when (fx< i n)
        (let* ((ch (string-ref sid i))
               (c  (char->integer ch)))
          (string-set! out i
            (if (or (and (fx>= c 48) (fx<= c 57))
                    (and (fx>= c 65) (fx<= c 90))
                    (and (fx>= c 97) (fx<= c 122))
                    (fx= c 45) (fx= c 95))
              ch
              #\_)))
        (lp (fx+ i 1))))
    out))

(def (dsc-ensure-dir! dir)
  (unless (host-storage-file-exists? dir)
    (with-exception-catcher %durable-checkpoint-codec-record-fault-false! (lambda () (host-storage-create-directory* dir)))))

(def +dsc-max-file-bytes+ 1048576)

(def (%dsc-lstat-info path)
  (with-exception-catcher %durable-checkpoint-codec-record-fault-false!
    (lambda () (host-storage-file-info path #f))))

(def (dsc-read-file-string path)
  (let ((info (%dsc-lstat-info path)))
    (if (not (and info
                  (eq? (host-file-info-type info) 'regular)
                  (<= (host-file-info-size info) +dsc-max-file-bytes+)))
      #f
      (with-exception-catcher %durable-checkpoint-codec-record-fault-false!
        (lambda ()
          (host-storage-call-with-input-file path
            (lambda (p)
              (let ((out (open-output-string)))
                (let lp ((count 0))
                  (let ((ch (read-char p)))
                    (cond
                     ((eof-object? ch) (get-output-string out))
                     ((>= count +dsc-max-file-bytes+) #f)
                     (else (write-char ch out) (lp (fx+ count 1))))))))))))))

(def %dsc-tmp-seq (make-atomic-fxbox 0))

(def (dsc-write-atomic-string! dst raw-str)
  (let ((existing (%dsc-lstat-info dst)))
    (when (and existing (not (eq? (host-file-info-type existing) 'regular)))
      (error "Refusing atomic checkpoint write onto non-regular or symlink target" dst)))
  (let* ((seq (fx+ 1 (atomic-fxbox+/fetch! %dsc-tmp-seq 1 (memory-order acquire-release))))
         (tmp (string-append dst ".dsc." (number->string (host-process-current-pid)) "." (number->string seq) ".tmp"))
         (ok? #f))
    (try
      (host-storage-call-with-output-file (list path: tmp truncate: #t)
        (lambda (p) (display raw-str p) (force-output p)))
      (host-storage-rename-file tmp dst)
      (set! ok? #t)
      (string-length raw-str)
      (finally
        (unless ok?
          (with-exception-catcher %durable-checkpoint-codec-record-fault-false!
            (lambda () (when (host-storage-file-exists? tmp) (host-storage-delete-file tmp)))))))))

(def (dsc-decode-slot-status code)
  (if (and (fixnum? code) (fx>= code 0) (fx< code (vector-length +dsc-slot-status-lut+)))
    (vector-ref +dsc-slot-status-lut+ code)
    'corrupt))

(def (dsc-decode-origin code)
  (if (and (fixnum? code) (fx>= code 0) (fx< code (vector-length +dsc-origin-lut+)))
    (vector-ref +dsc-origin-lut+ code)
    'none))

(def (dsc-decode-recovery-status code)
  (if (and (fixnum? code) (fx>= code 0) (fx< code (vector-length +dsc-recovery-status-lut+)))
    (vector-ref +dsc-recovery-status-lut+ code)
    'both-rejected))

(def (dsc-decode-rotation-action code)
  (if (and (fixnum? code) (fx>= code 0) (fx< code (vector-length +dsc-rotation-action-lut+)))
    (vector-ref +dsc-rotation-action-lut+ code)
    'reject-regress))

(def (durable-streaming-checkpoint-caps)
  +dsc-cap-all+)

(def (emmu-has-durable-streaming-checkpoint?)
  (= (bitwise-and (durable-streaming-checkpoint-caps) +dsc-cap-all+)
     +dsc-cap-all+))

(def (compute-dsc-geometry-digest n-layers n-experts hidden-dim shared-ffn
                                  expert-ffn vocab-size top-k)
  (let* ((off +dsc-geom-tag-len+)
         (buf (make-u8vector (fx+ off 28) 0)))
    (subu8vector-move! +dsc-geom-tag+ 0 off buf 0)
    (%put-le32! buf off         (%u32-safe n-layers))
    (%put-le32! buf (fx+ off 4) (%u32-safe n-experts))
    (%put-le32! buf (fx+ off 8) (%u32-safe hidden-dim))
    (%put-le32! buf (fx+ off 12) (%u32-safe shared-ffn))
    (%put-le32! buf (fx+ off 16) (%u32-safe expert-ffn))
    (%put-le32! buf (fx+ off 20) (%u32-safe vocab-size))
    (%put-le32! buf (fx+ off 24) (%u32-safe top-k))
    (let ((v (%load-le64 (host-crypto-sha256 buf))))
      (if (= v 0) 1 v))))

(def (compute-dsc-session-key-hash sid)
  (if (and (string? sid) (fx> (string-length sid) 0))
    (let* ((sb   (%str->ascii-u8 sid))
           (slen (u8vector-length sb))
           (off  +dsc-sess-tag-len+)
           (buf  (make-u8vector (fx+ off 4 slen) 0)))
      (subu8vector-move! +dsc-sess-tag+ 0 off buf 0)
      (%put-le32! buf off slen)
      (subu8vector-move! sb 0 slen buf (fx+ off 4))
      (let ((v (%load-le64 (host-crypto-sha256 buf))))
        (if (= v 0) 1 v)))
    0))

(def (dsc-validate-structural? rec)
  (and (DurableCheckpointRecord? rec)
       (let ((sid  (DurableCheckpointRecord-session-id rec))
             (ten  (DurableCheckpointRecord-tenant-domain rec))
             (skh  (DurableCheckpointRecord-session-key-hash rec))
             (epg  (DurableCheckpointRecord-epoch-gen rec))
             (tot  (DurableCheckpointRecord-total-tokens rec))
             (cseq (DurableCheckpointRecord-committed-seq rec))
             (ctok (DurableCheckpointRecord-chunk-tokens rec))
             (sby  (DurableCheckpointRecord-slot-bytes rec))
             (cms  (DurableCheckpointRecord-created-ms rec))
             (ttl  (DurableCheckpointRecord-ttl-ms rec))
             (ql   (DurableCheckpointRecord-quarantine-latched? rec))
             (ae   (DurableCheckpointRecord-audit-exact? rec))
             (gd   (DurableCheckpointRecord-geometry-digest rec))
             (shex (DurableCheckpointRecord-seal-hex rec)))
         (and (string? sid) (fx> (string-length sid) 0)
              (dsc-exact-nonneg-int? ten) (> ten 0) (<= ten +dsc-u32-max+)
              (dsc-exact-nonneg-int? skh) (> skh 0) (<= skh +dsc-u64-max+)
              (dsc-exact-nonneg-int? epg) (> epg 0) (<= epg +dsc-u64-max+)
              (dsc-exact-nonneg-int? tot) (> tot 0) (<= tot +dsc-max-total-toks+)
              (dsc-exact-nonneg-int? cseq) (<= cseq tot)
              (dsc-exact-nonneg-int? ctok) (> ctok 0) (<= ctok +dsc-max-chunk-toks+)
              (dsc-exact-nonneg-int? sby) (<= sby +dsc-u64-max+)
              (dsc-exact-nonneg-int? cms) (<= cms +dsc-u64-max+)
              (dsc-exact-nonneg-int? ttl) (> ttl 0) (<= ttl +dsc-u64-max+)
              (boolean? ql)
              (boolean? ae)
              (dsc-exact-nonneg-int? gd) (> gd 0) (<= gd +dsc-u64-max+)
              (string? shex)))))

(def (%dsc-compute-seal-u8 (rec : DurableCheckpointRecord))
  (let* ((off   +dsc-domain-tag-len+)
         (buf   (make-u8vector (fx+ off 88) 0))
         (flags (fxior (if (DurableCheckpointRecord-quarantine-latched? rec) 1 0)
                       (if (DurableCheckpointRecord-audit-exact? rec) 2 0))))
    (subu8vector-move! +dsc-domain-tag+ 0 off buf 0)
    (%put-le32! buf off          +dsc-magic+)
    (%put-le32! buf (fx+ off 4)  +dsc-schema-version+)
    (%put-le32! buf (fx+ off 8)  (%u32-safe (DurableCheckpointRecord-tenant-domain rec)))
    (%put-le32! buf (fx+ off 12) flags)
    (%put-le64! buf (fx+ off 16) (dsc-u64-safe (DurableCheckpointRecord-session-key-hash rec)))
    (%put-le64! buf (fx+ off 24) (dsc-u64-safe (DurableCheckpointRecord-epoch-gen rec)))
    (%put-le64! buf (fx+ off 32) (dsc-u64-safe (DurableCheckpointRecord-total-tokens rec)))
    (%put-le64! buf (fx+ off 40) (dsc-u64-safe (DurableCheckpointRecord-committed-seq rec)))
    (%put-le64! buf (fx+ off 48) (dsc-u64-safe (DurableCheckpointRecord-chunk-tokens rec)))
    (%put-le64! buf (fx+ off 56) (dsc-u64-safe (DurableCheckpointRecord-slot-bytes rec)))
    (%put-le64! buf (fx+ off 64) (dsc-u64-safe (DurableCheckpointRecord-created-ms rec)))
    (%put-le64! buf (fx+ off 72) (dsc-u64-safe (DurableCheckpointRecord-ttl-ms rec)))
    (%put-le64! buf (fx+ off 80) (dsc-u64-safe (DurableCheckpointRecord-geometry-digest rec)))
    (host-crypto-sha256 buf)))

(def (dsc-record->params-u64 (rec : DurableCheckpointRecord))
  (u64vector
    (dsc-u64-safe (DurableCheckpointRecord-tenant-domain rec))
    (dsc-u64-safe (DurableCheckpointRecord-session-key-hash rec))
    (dsc-u64-safe (DurableCheckpointRecord-epoch-gen rec))
    (dsc-u64-safe (DurableCheckpointRecord-total-tokens rec))
    (dsc-u64-safe (DurableCheckpointRecord-committed-seq rec))
    (dsc-u64-safe (DurableCheckpointRecord-chunk-tokens rec))
    (dsc-u64-safe (DurableCheckpointRecord-slot-bytes rec))
    (dsc-u64-safe (DurableCheckpointRecord-created-ms rec))
    (dsc-u64-safe (DurableCheckpointRecord-ttl-ms rec))
    (if (DurableCheckpointRecord-quarantine-latched? rec) 1 0)
    (if (DurableCheckpointRecord-audit-exact? rec) 1 0)
    (dsc-u64-safe (DurableCheckpointRecord-geometry-digest rec))))

(def (seal-durable-checkpoint-record (rec : DurableCheckpointRecord))
  (if (not (dsc-validate-structural? rec))
    (values #f "")
    (values #t (hex-encode (%dsc-compute-seal-u8 rec)))))

(def (%dsc-validate-cursor committed-seq resume-cursor total-tokens chunk-tokens)
  (cond
   ((or (= total-tokens 0) (> total-tokens +dsc-max-total-toks+)
        (= chunk-tokens 0) (> chunk-tokens +dsc-max-chunk-toks+)
        (> committed-seq total-tokens))
    (values 'invalid committed-seq committed-seq 0))
   ((< resume-cursor committed-seq)
    (values 'replay committed-seq committed-seq 0))
   ((> resume-cursor committed-seq)
    (values 'ahead committed-seq committed-seq 0))
   ((= committed-seq total-tokens)
    (values 'done total-tokens total-tokens 0))
   (else
    (let* ((rem  (- total-tokens committed-seq))
           (step (min rem chunk-tokens)))
      (values 'ok committed-seq (+ committed-seq step) step)))))

(def (%dsc-evaluate-slot present? parse-ok? rec seal-u8 req-tenant exp-skh exp-geom now-ms)
  (cond
   ((not present?) 'absent)
   ((or (not parse-ok?) (not (DurableCheckpointRecord? rec)) (not (u8vector? seal-u8)))
    'corrupt)
   ((not (dsc-ct-eq-u8? (%dsc-compute-seal-u8 rec) seal-u8)) 'tampered)
   ((not (dsc-validate-structural? rec)) 'invalid-schema)
   ((or (= exp-skh 0) (not (= (DurableCheckpointRecord-session-key-hash rec) exp-skh)))
    'tampered)
   ((or (= req-tenant 0) (not (= (DurableCheckpointRecord-tenant-domain rec) req-tenant)))
    'tenant-mismatch)
   ((or (= exp-geom 0) (not (= (DurableCheckpointRecord-geometry-digest rec) exp-geom)))
    'geometry-mismatch)
   ((or (not (dsc-exact-nonneg-int? now-ms))
        (< now-ms (DurableCheckpointRecord-created-ms rec))
        (> (- now-ms (DurableCheckpointRecord-created-ms rec))
           (DurableCheckpointRecord-ttl-ms rec)))
    'expired)
   (else 'valid)))

;; Pure Gerbil-Scheme poison-proof Dual-Slot A/B rotation guard.
;; Returns (values allow-write? rotate-to-prev? rotation-action-sym http-status).
(def (dsc-check-rotation-pure primary-present? primary-parse-ok? old-rec old-seal-u8 new-rec)
  (cond
   ((not (dsc-validate-structural? new-rec))
    (values #f #f 'reject-regress 409))
   ((not primary-present?)
    (values #t #f 'skip-absent 200))
   ((or (not primary-parse-ok?)
        (not (DurableCheckpointRecord? old-rec))
        (not (u8vector? old-seal-u8))
        (not (dsc-ct-eq-u8? (%dsc-compute-seal-u8 old-rec) old-seal-u8))
        (not (dsc-validate-structural? old-rec)))
    (values #t #f 'skip-poisoned 200))
   ((or (not (= (DurableCheckpointRecord-tenant-domain old-rec)
                (DurableCheckpointRecord-tenant-domain new-rec)))
        (not (= (DurableCheckpointRecord-session-key-hash old-rec)
                (DurableCheckpointRecord-session-key-hash new-rec)))
        (not (= (DurableCheckpointRecord-geometry-digest old-rec)
                (DurableCheckpointRecord-geometry-digest new-rec)))
        (<= (DurableCheckpointRecord-epoch-gen new-rec)
            (DurableCheckpointRecord-epoch-gen old-rec))
        (< (DurableCheckpointRecord-committed-seq new-rec)
           (DurableCheckpointRecord-committed-seq old-rec))
        (and (DurableCheckpointRecord-quarantine-latched? old-rec)
             (not (DurableCheckpointRecord-quarantine-latched? new-rec))))
    (values #f #f 'reject-regress 409))
   (else
    (values #t #t 'promote 200))))

;; Pure Gerbil-Scheme Dual-Slot A/B cryptographic arbitration & recovery planner.
(def (dsc-verify-and-plan-recovery-pure
       a-present? a-parse-ok? a-rec a-seal-u8
       b-present? b-parse-ok? b-rec b-seal-u8
       req-tenant exp-skh exp-geom now-ms client-cursor live-fw?)
  (let ((ten (if (and (dsc-exact-nonneg-int? req-tenant) (<= req-tenant +dsc-u32-max+))
               req-tenant 0)))
    (if (= ten 0)
      `((admitted? . #f) (http-status . 403) (recovery-status . tenant-denied)
        (origin . none) (slot-a-status . absent) (slot-b-status . absent))
      (let* ((sa (%dsc-evaluate-slot a-present? a-parse-ok? a-rec a-seal-u8 ten exp-skh exp-geom now-ms))
             (sb (%dsc-evaluate-slot b-present? b-parse-ok? b-rec b-seal-u8 ten exp-skh exp-geom now-ms))
             (a-ok? (eq? sa 'valid))
             (b-ok? (eq? sb 'valid)))
        (cond
         ((and (not a-ok?) (not b-ok?))
          (let-values (((hcode rstat)
                        (cond
                         ((or (eq? sa 'tenant-mismatch) (eq? sb 'tenant-mismatch))
                          (values 403 'tenant-denied))
                         ((or (eq? sa 'expired) (eq? sb 'expired))
                          (values 410 'expired))
                         ((or (eq? sa 'geometry-mismatch) (eq? sb 'geometry-mismatch))
                          (values 409 'geometry-mismatch))
                         (else (values 409 'both-rejected)))))
            `((admitted? . #f) (http-status . ,hcode) (recovery-status . ,rstat)
              (origin . none) (slot-a-status . ,sa) (slot-b-status . ,sb))))
         (else
          (let* ((pick-b? (or (not a-ok?)
                              (and b-ok? (> (DurableCheckpointRecord-epoch-gen b-rec)
                                            (DurableCheckpointRecord-epoch-gen a-rec)))))
                 (winner  (if pick-b? b-rec a-rec))
                 (origin  (if pick-b? 'previous 'primary))
                 (fb?     pick-b?)
                 (heal?   pick-b?)
                 (eff-q?  (or (DurableCheckpointRecord-quarantine-latched? winner) (if live-fw? #t #f)))
                 (eff-a?  (or (DurableCheckpointRecord-audit-exact? winner) eff-q?))
                 (cseq    (DurableCheckpointRecord-committed-seq winner))
                 (tot     (DurableCheckpointRecord-total-tokens winner))
                 (ctok    (DurableCheckpointRecord-chunk-tokens winner))
                 (epg     (DurableCheckpointRecord-epoch-gen winner))
                 (cur-u64 (if (dsc-exact-nonneg-int? client-cursor) client-cursor (+ +dsc-u32-max+ 1))))
            (let-values (((cst emit-s emit-e _ec)
                          (%dsc-validate-cursor cseq (min cur-u64 +dsc-u32-max+) tot ctok)))
              (if (or (not (or (eq? cst 'ok) (eq? cst 'done)))
                      (> cur-u64 +dsc-u32-max+))
                `((admitted? . #f) (http-status . 409) (recovery-status . cursor-conflict)
                  (origin . ,origin) (slot-a-status . ,sa) (slot-b-status . ,sb))
                (let ((done? (or (eq? cst 'done) (>= emit-e tot)))
                      (nxt-ep (if (< epg +dsc-u64-max+) (+ epg 1) +dsc-u64-max+)))
                  `((admitted? . #t) (http-status . 200) (recovery-status . ok)
                    (origin . ,origin) (slot-a-status . ,sa) (slot-b-status . ,sb)
                    (fallback-used? . ,fb?) (self-heal-primary? . ,heal?)
                    (effective-quarantine? . ,eff-q?) (effective-audit-exact? . ,eff-a?)
                    (is-done? . ,done?) (recovered-epoch-gen . ,epg) (next-epoch-gen . ,nxt-ep)
                    (emit-start . ,emit-s) (emit-end . ,emit-e))))))))))))

(def (dsc-record->json-string (rec : DurableCheckpointRecord) geom-alist escape-alist)
  (json->string
    (hash ("format" +dsc-format-tag+)
          ("session_id" (DurableCheckpointRecord-session-id rec))
          ("tenant_domain" (DurableCheckpointRecord-tenant-domain rec))
          ("session_key_hash" (number->string (DurableCheckpointRecord-session-key-hash rec)))
          ("epoch_gen" (DurableCheckpointRecord-epoch-gen rec))
          ("total_tokens" (DurableCheckpointRecord-total-tokens rec))
          ("committed_seq" (DurableCheckpointRecord-committed-seq rec))
          ("chunk_tokens" (DurableCheckpointRecord-chunk-tokens rec))
          ("slot_bytes" (DurableCheckpointRecord-slot-bytes rec))
          ("created_ms" (DurableCheckpointRecord-created-ms rec))
          ("ttl_ms" (DurableCheckpointRecord-ttl-ms rec))
          ("quarantine_latched" (if (DurableCheckpointRecord-quarantine-latched? rec) #t #f))
          ("audit_exact" (if (DurableCheckpointRecord-audit-exact? rec) #t #f))
          ("geometry_digest" (number->string (DurableCheckpointRecord-geometry-digest rec)))
          ("seal_sha256" (DurableCheckpointRecord-seal-hex rec))
          ("n_layers" (cdr (assq 'n-layers geom-alist)))
          ("n_experts" (cdr (assq 'n-experts geom-alist)))
          ("hidden_dim" (cdr (assq 'hidden-dim geom-alist)))
          ("shared_ffn" (cdr (assq 'shffn geom-alist)))
          ("expert_ffn" (cdr (assq 'sffn geom-alist)))
          ("vocab_size" (cdr (assq 'vocab-size geom-alist)))
          ("top_k" (cdr (assq 'top-k geom-alist)))
          ("n_hot" (cdr (assq 'n-hot geom-alist)))
          ("cand_count" (cdr (assq 'cand-count geom-alist)))
          ("cand_elide" (cdr (assq 'cand-elide escape-alist)))
          ("cand_jf" (cdr (assq 'cand-jf escape-alist)))
          ("verified_ms" (if (cdr (assq 'verified-ms? escape-alist)) #t #f))
          ("delta_ready" (if (cdr (assq 'delta-ready? escape-alist)) #t #f)))))

(def %dsc-json-keys
  '("format" "session_id" "tenant_domain" "session_key_hash" "epoch_gen"
    "total_tokens" "committed_seq" "chunk_tokens" "slot_bytes" "created_ms"
    "ttl_ms" "quarantine_latched" "audit_exact" "geometry_digest" "seal_sha256"
    "n_layers" "n_experts" "hidden_dim" "shared_ffn" "expert_ffn" "vocab_size"
    "top_k" "n_hot" "cand_count" "cand_elide" "cand_jf" "verified_ms" "delta_ready"))

;; Load-time immutable O(1) JSON key set (zero runtime mutation, zero list alloc).
(def +dsc-json-key-count+ (length %dsc-json-keys))

(def +dsc-json-key-set+
  (let ((ht (make-hash-table size: 64)))
    (for-each (lambda (k) (hash-put! ht k #t)) %dsc-json-keys)
    ht))

(def (dsc-json-key-known? k) => :boolean
  (and (string? k) (hash-key? +dsc-json-key-set+ k)))

(def (dsc-codec-sealed?) => :boolean
  (and (fx= (hash-length +dsc-json-key-set+) +dsc-json-key-count+)
       (fx= (vector-length +dsc-slot-status-lut+) 8)
       (fx= (vector-length +dsc-origin-lut+) 3)
       (fx= (vector-length +dsc-recovery-status-lut+) 6)
       (fx= (vector-length +dsc-rotation-action-lut+) 3)
       (emmu-has-durable-streaming-checkpoint?)))

(def (%dsc-exact-keys? doc)
  (and (hash-table? doc)
       (fx= (hash-length doc) +dsc-json-key-count+)
       (let ((ok? #t))
         (hash-for-each
           (lambda (k _v)
             (unless (hash-key? +dsc-json-key-set+ k)
               (set! ok? #f)))
           doc)
         ok?)))

(def (%dsc-u32? v)
  (and (dsc-exact-nonneg-int? v) (<= v +dsc-u32-max+)))

(def (%dsc-ascii-decimal-digits? s)
  (let ((n (string-length s)))
    (and (fx> n 0)
         (fx<= n 20)
         (let lp ((i 0))
           (if (fx= i n)
             #t
             (let ((c (char->integer (string-ref s i))))
               (and (fx>= c 48) (fx<= c 57) (lp (fx+ i 1)))))))))

(def (%parse-u64-field v)
  (cond ((and (dsc-exact-nonneg-int? v) (<= v +dsc-u64-max+)) v)
        ((and (string? v) (%dsc-ascii-decimal-digits? v))
         (let ((n (string->number v)))
           (and (dsc-exact-nonneg-int? n) (<= n +dsc-u64-max+) n)))
        (else #f)))

(def (dsc-parse-checkpoint-json raw)
  (let ((zero-p (make-u64vector 12 0))
        (zero-s (make-u8vector 32 0)))
    (if (not (and (string? raw) (> (string-length raw) 0)))
      (values #f zero-p zero-s #f #f #f)
      (let ((doc (with-exception-catcher %durable-checkpoint-codec-record-fault-false!
                   (lambda () (string->json raw %dsc-json-read-opts)))))
        (if (not (%dsc-exact-keys? doc))
          (values #f zero-p zero-s #f #f #f)
          (let* ((fmt (hash-get doc "format"))
                 (sid (hash-get doc "session_id"))
                 (ten (hash-get doc "tenant_domain"))
                 (skh (%parse-u64-field (hash-get doc "session_key_hash")))
                 (epg (%parse-u64-field (hash-get doc "epoch_gen")))
                 (tot (%parse-u64-field (hash-get doc "total_tokens")))
                 (cseq (%parse-u64-field (hash-get doc "committed_seq")))
                 (ctok (%parse-u64-field (hash-get doc "chunk_tokens")))
                 (sby (%parse-u64-field (hash-get doc "slot_bytes")))
                 (cms (%parse-u64-field (hash-get doc "created_ms")))
                 (tms (%parse-u64-field (hash-get doc "ttl_ms")))
                 (ql  (hash-get doc "quarantine_latched"))
                 (ae  (hash-get doc "audit_exact"))
                 (gd  (%parse-u64-field (hash-get doc "geometry_digest")))
                 (shex (hash-get doc "seal_sha256"))
                 (su8 (%hex->u8-32 shex))
                 (nl (hash-get doc "n_layers")) (ne (hash-get doc "n_experts"))
                 (hd (hash-get doc "hidden_dim")) (shf (hash-get doc "shared_ffn"))
                 (exf (hash-get doc "expert_ffn")) (vs (hash-get doc "vocab_size"))
                 (tk (hash-get doc "top_k")) (nh (hash-get doc "n_hot"))
                 (cc (hash-get doc "cand_count")) (ce (hash-get doc "cand_elide"))
                 (cj (hash-get doc "cand_jf")) (vm (hash-get doc "verified_ms"))
                 (dr (hash-get doc "delta_ready")))
            (if (and (equal? fmt +dsc-format-tag+)
                     (string? sid) (> (string-length sid) 0)
                     (%dsc-u32? ten)
                     skh epg tot cseq ctok sby cms tms gd
                     (boolean? ql) (boolean? ae) su8
                     (%dsc-u32? nl) (%dsc-u32? ne)
                     (%dsc-u32? hd) (%dsc-u32? shf)
                     (%dsc-u32? exf) (%dsc-u32? vs)
                     (%dsc-u32? tk) (%dsc-u32? nh)
                     (%dsc-u32? cc) (%dsc-u32? ce)
                     (%dsc-u32? cj) (boolean? vm) (boolean? dr))
              (let* ((rec (make-DurableCheckpointRecord
                            sid ten skh epg tot cseq ctok sby cms tms
                            ql ae gd shex))
                     (geom `((n-layers . ,nl) (n-experts . ,ne) (hidden-dim . ,hd)
                             (shffn . ,shf) (sffn . ,exf) (vocab-size . ,vs)
                             (top-k . ,tk) (n-hot . ,nh) (cand-count . ,cc)))
                     (esc  `((cand-elide . ,ce) (cand-jf . ,cj)
                             (verified-ms? . ,vm) (delta-ready? . ,dr))))
                (values #t (dsc-record->params-u64 rec) su8 rec geom esc))
              (values #f zero-p zero-s #f #f #f))))))))
