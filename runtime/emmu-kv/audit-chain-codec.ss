;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme FIPS 180-4 SHA-256 Audit Chain Codec, Link Verifier,
;;; Rotation/Policy-Reload Validators, & JSONL Parser
;;; (`runtime/emmu-kv/audit-chain-codec.ss`).

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode hex-decode-fixed u8-ct-equal?)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le! u8-put-u64-le!)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-call-with-input-file
                 host-storage-create-directory*
                 host-storage-file-exists?
                 host-storage-path-expand)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability host-crypto-sha256))

(export
  +acpr-caps-all+
  +acpr-default-max-sessions+
  +acpr-default-max-bytes+
  +acpr-default-max-tokens+
  +acpr-default-max-audit-bytes+
  +acpr-min-audit-bytes+
  +acpr-max-sessions-cap+
  +acpr-max-bytes-cap+
  +acpr-max-tokens-cap+
  +acpr-max-audit-bytes-cap+
  +acpr-u64-max+
  +acpr-domain-tag+
  +acpr-domain-tag-len+
  +acpr-event-kind-sym->code+
  +acpr-event-kind-str->code+
  +acpr-code->event-kind-vec+
  audit-chain-event-kind-valid?
  audit-chain-policy-limits-valid?
  audit-chain-policy-reload-sealed?
  audit-chain-policy-reload-caps
  emmu-has-audit-chain-policy-reload?
  %acpr-ct-eq32?
  %u8vec->hex
  %hex->u8vec32
  %genesis-hash32
  %sha256-string
  %acpr-compute-entry-hash
  %acpr-verify-chain-link
  %acpr-plan-audit-rotation
  %acpr-validate-policy-reload
  %acpr-classify-sighup-latch
  %event-kind->code
  %code->event-kind
  %sanitize-detail
  %format-audit-jsonl
  %parse-audit-jsonl-line
  %read-file-lines
  %ensure-dir!
  %active-audit-path
  %rotated-audit-path)

(def +acpr-caps-all+ 31)
(def +acpr-default-max-sessions+ 4)
(def +acpr-default-max-bytes+ (* 64 1024 1024))
(def +acpr-default-max-tokens+ 16384)
(def +acpr-default-max-audit-bytes+ (* 4 1024 1024))
(def +acpr-min-audit-bytes+ 256)
(def +acpr-max-sessions-cap+ 1048576)
(def +acpr-max-bytes-cap+ (arithmetic-shift 1 50))
(def +acpr-max-tokens-cap+ (arithmetic-shift 1 40))
(def +acpr-max-audit-bytes-cap+ (arithmetic-shift 1 40))
(def +acpr-u64-max+ 18446744073709551615)
(def +acpr-domain-tag+ (string->utf8 "KONT-EMMU-AUDIT-CHAIN-V1"))
(def +acpr-domain-tag-len+ (u8vector-length +acpr-domain-tag+))

(def +acpr-event-kind-sym->code+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'quota-admit 1)
    (hash-put! ht 'quota-reject 2)
    (hash-put! ht 'policy-reload 3)
    (hash-put! ht 'sighup-reload 4)
    (hash-put! ht 'drain-seal 5)
    (hash-put! ht 'operator-note 6)
    ht))

(def +acpr-event-kind-str->code+
  (let ((ht (make-hash-table)))
    (hash-put! ht "quota-admit" 1)
    (hash-put! ht "quota-reject" 2)
    (hash-put! ht "policy-reload" 3)
    (hash-put! ht "sighup-reload" 4)
    (hash-put! ht "drain-seal" 5)
    (hash-put! ht "operator-note" 6)
    ht))

(def +acpr-code->event-kind-vec+
  '#(invalid quota-admit quota-reject policy-reload sighup-reload drain-seal operator-note))

(def +acpr-key-seq+            "\"seq\":")
(def +acpr-key-policy-epoch+   "\"policy_epoch\":")
(def +acpr-key-tenant-domain+  "\"tenant_domain\":")
(def +acpr-key-event-kind+     "\"event_kind\":\"")
(def +acpr-key-http-status+    "\"http_status\":")
(def +acpr-key-payload-digest+ "\"payload_digest\":\"")
(def +acpr-key-prev-hash+      "\"prev_hash\":\"")
(def +acpr-key-entry-hash+     "\"entry_hash\":\"")
(def +acpr-key-detail+         "\"detail\":\"")

(def (%event-kind->code sym) => :fixnum
  (cond
   ((symbol? sym) (:- (hash-ref +acpr-event-kind-sym->code+ sym 0) :fixnum))
   ((string? sym) (:- (hash-ref +acpr-event-kind-str->code+ sym 0) :fixnum))
   (else 0)))

(def (%code->event-kind (code : :fixnum))
  (if (and (fx>= code 1) (fx<= code 6))
    (vector-ref +acpr-code->event-kind-vec+ code)
    'invalid))

(def (audit-chain-event-kind-valid? kind) => :boolean
  (fx> (%event-kind->code kind) 0))

(def (audit-chain-policy-limits-valid? max-sessions max-bytes max-tokens max-audit-bytes) => :boolean
  (and (exact-integer? max-sessions) (> max-sessions 0) (<= max-sessions +acpr-max-sessions-cap+)
       (exact-integer? max-bytes) (> max-bytes 0) (<= max-bytes +acpr-max-bytes-cap+)
       (exact-integer? max-tokens) (> max-tokens 0) (<= max-tokens +acpr-max-tokens-cap+)
       (exact-integer? max-audit-bytes) (>= max-audit-bytes +acpr-min-audit-bytes+)
       (<= max-audit-bytes +acpr-max-audit-bytes-cap+)))

(def (audit-chain-policy-reload-sealed?) => :boolean
  (and (fx= +acpr-caps-all+ 31)
       (fx= (hash-length +acpr-event-kind-sym->code+) 6)
       (fx= (hash-length +acpr-event-kind-str->code+) 6)
       (fx= +acpr-domain-tag-len+ 24)))

(def (audit-chain-policy-reload-caps) +acpr-caps-all+)

(def (emmu-has-audit-chain-policy-reload?)
  (= (audit-chain-policy-reload-caps) +acpr-caps-all+))

(def (%acpr-ct-eq32? a b)        (u8-ct-equal? a b 32))
(def (%u8vec->hex (u : :u8vector)) (hex-encode u))
(def (%hex->u8vec32 (s : :string)) (hex-decode-fixed s 32))
(def (%genesis-hash32)           (make-u8vector 32 0))
(def (%sha256-string (s : :string)) (host-crypto-sha256 (string->utf8 s)))

(def (%acpr-compute-entry-hash prev-hash seq policy-epoch tenant-domain
                               event-kind http-status payload-digest)
  (if (or (not (u8vector? prev-hash)) (not (fx= (u8vector-length prev-hash) 32))
          (not (u8vector? payload-digest)) (not (fx= (u8vector-length payload-digest) 32))
          (<= seq 0) (< policy-epoch 0) (< tenant-domain 0)
          (or (fx< event-kind 1) (fx> event-kind 6)) (< http-status 0))
    #f
    (let* ((dlen +acpr-domain-tag-len+)
           (p-off dlen)
           (m-off (fx+ p-off 32))
           (d-off (fx+ m-off 28))
           (frame (make-u8vector (fx+ d-off 32) 0)))
      (subu8vector-move! +acpr-domain-tag+ 0 dlen frame 0)
      (subu8vector-move! prev-hash 0 32 frame p-off)
      (u8-put-u64-le! frame m-off seq)
      (u8-put-u64-le! frame (fx+ m-off 8) policy-epoch)
      (u8-put-u32-le! frame (fx+ m-off 16) tenant-domain)
      (u8-put-u32-le! frame (fx+ m-off 20) event-kind)
      (u8-put-u32-le! frame (fx+ m-off 24) http-status)
      (subu8vector-move! payload-digest 0 32 frame d-off)
      (host-crypto-sha256 frame))))

(def (%acpr-verify-chain-link exp-seq exp-prev ent-seq ent-prev
                              policy-epoch tenant-domain event-kind http-status
                              payload-digest claimed-hash)
  (cond
   ((or (not (u8vector? exp-prev)) (not (u8vector? ent-prev))
        (not (u8vector? payload-digest)) (not (u8vector? claimed-hash))
        (<= exp-seq 0) (< event-kind 1) (> event-kind 6))
    (values #f 'invalid 422 exp-seq))
   ((not (= ent-seq exp-seq))
    (values #f 'seq-gap 422 exp-seq))
   ((not (%acpr-ct-eq32? ent-prev exp-prev))
    (values #f 'prev-mismatch 422 exp-seq))
   (else
    (let ((recomputed (%acpr-compute-entry-hash
                        ent-prev ent-seq policy-epoch tenant-domain
                        event-kind http-status payload-digest)))
      (cond
       ((not recomputed) (values #f 'invalid 422 exp-seq))
       ((not (%acpr-ct-eq32? recomputed claimed-hash))
        (values #f 'hash-tamper 422 exp-seq))
       (else
        (values #t 'ok 200 (if (< exp-seq +acpr-u64-max+) (+ exp-seq 1) +acpr-u64-max+))))))))

(def (%acpr-plan-audit-rotation cur-bytes entry-bytes max-audit-bytes cur-rotations)
  (cond
   ((or (<= entry-bytes 0) (< max-audit-bytes +acpr-min-audit-bytes+))
    (values #f cur-bytes cur-rotations))
   ((and (> cur-bytes 0)
         (or (> cur-bytes max-audit-bytes)
             (> entry-bytes (- max-audit-bytes cur-bytes))))
    (values #t entry-bytes
            (if (< cur-rotations +acpr-u64-max+) (+ cur-rotations 1) +acpr-u64-max+)))
   (else
    (values #f (min (+ cur-bytes entry-bytes) +acpr-u64-max+) cur-rotations))))

(def (%acpr-validate-policy-reload cur-ep new-ep cur-ms cur-mb cur-mt cur-ma
                                   new-ms new-mb new-mt new-ma)
  (cond
   ((not (audit-chain-policy-limits-valid? new-ms new-mb new-mt new-ma))
    (values #f 'invalid-limits 400 cur-ep cur-ms cur-mb cur-mt cur-ma))
   ((<= new-ep cur-ep)
    (values #f 'stale-epoch 409 cur-ep cur-ms cur-mb cur-mt cur-ma))
   (else
    (values #t 'applied 200 new-ep new-ms new-mb new-mt new-ma))))

(def (%acpr-classify-sighup-latch prev-seen cur-sig)
  (if (> cur-sig prev-seen)
    (values #t cur-sig (- cur-sig prev-seen))
    (values #f prev-seen 0)))

(def (%unsafe-detail-char? (ch : :char)) => :boolean
  (let ((cp (char->integer ch)))
    (or (fx< cp 32) (char=? ch #\") (char=? ch #\\))))

;; Sanitize detail string to single-line safe JSON characters (zero-alloc fast path when clean).
(def (%sanitize-detail (s : :string)) => :string
  (let ((n (string-length s)))
    (let scan ((i 0))
      (cond
       ((fx>= i n) s)
       ((%unsafe-detail-char? (string-ref s i))
        (let ((out (make-string n #\space)))
          (let cp ((j 0))
            (when (fx< j i)
              (string-set! out j (string-ref s j))
              (cp (fx+ j 1))))
          (let fill ((j i))
            (when (fx< j n)
              (let ((ch (string-ref s j)))
                (string-set! out j (if (%unsafe-detail-char? ch) #\_ ch)))
              (fill (fx+ j 1))))
          out))
       (else (scan (fx+ i 1)))))))

(def (%format-audit-jsonl (seq : :integer) (epoch : :integer) (tenant : :integer)
                          (kind-sym : :symbol) (http-status : :integer)
                          (payload-hex : :string) (prev-hex : :string)
                          (entry-hex : :string) (detail : :string))
  (string-append
    "{\"seq\":" (number->string seq)
    ",\"policy_epoch\":" (number->string epoch)
    ",\"tenant_domain\":" (number->string tenant)
    ",\"event_kind\":\"" (symbol->string kind-sym) "\""
    ",\"http_status\":" (number->string http-status)
    ",\"payload_digest\":\"" payload-hex "\""
    ",\"prev_hash\":\"" prev-hex "\""
    ",\"entry_hash\":\"" entry-hex "\""
    ",\"detail\":\"" detail "\"}\n"))

(def (%find-substr (hay : :string) (needle : :string) (start : :fixnum))
  (let* ((hlen (string-length hay))
         (nlen (string-length needle))
         (limit (fx- hlen nlen)))
    (let loop ((i start))
      (cond
       ((fx> i limit) #f)
       ((let match ((j 0))
          (cond
           ((fx>= j nlen) #t)
           ((char=? (string-ref hay (fx+ i j)) (string-ref needle j)) (match (fx+ j 1)))
           (else #f)))
        i)
       (else (loop (fx+ i 1)))))))

(def (%extract-json-int-pat (line : :string) (pat : :string))
  (let ((pos (%find-substr line pat 0)))
    (if (not pos) #f
      (let ((s (fx+ pos (string-length pat))) (n (string-length line)))
        (let loop ((i s) (acc 0))
          (if (fx< i n)
            (let ((cp (char->integer (string-ref line i))))
              (if (and (fx>= cp 48) (fx<= cp 57))
                (loop (fx+ i 1) (+ (* acc 10) (fx- cp 48)))
                (if (fx> i s) acc #f)))
            (if (fx> i s) acc #f)))))))

(def (%extract-json-str-pat (line : :string) (pat : :string))
  (let ((pos (%find-substr line pat 0)))
    (if (not pos) #f
      (let ((s (fx+ pos (string-length pat))) (n (string-length line)))
        (let loop ((i s))
          (cond
           ((fx>= i n) #f)
           ((char=? (string-ref line i) #\") (substring line s i))
           (else (loop (fx+ i 1)))))))))

(def (%parse-audit-jsonl-line (line : :string))
  (let ((seq    (%extract-json-int-pat line +acpr-key-seq+))
        (epoch  (%extract-json-int-pat line +acpr-key-policy-epoch+))
        (tenant (%extract-json-int-pat line +acpr-key-tenant-domain+))
        (kind-s (%extract-json-str-pat line +acpr-key-event-kind+))
        (hstat  (%extract-json-int-pat line +acpr-key-http-status+))
        (pdig-s (%extract-json-str-pat line +acpr-key-payload-digest+))
        (prev-s (%extract-json-str-pat line +acpr-key-prev-hash+))
        (hash-s (%extract-json-str-pat line +acpr-key-entry-hash+))
        (detail (%extract-json-str-pat line +acpr-key-detail+)))
    (if (and (integer? seq) (integer? epoch) (integer? tenant)
             (string? kind-s) (integer? hstat)
             (string? pdig-s) (string? prev-s) (string? hash-s) (string? detail))
      (let ((pdig (%hex->u8vec32 pdig-s))
            (prev (%hex->u8vec32 prev-s))
            (eh   (%hex->u8vec32 hash-s))
            (kcd  (%event-kind->code kind-s)))
        (if (and pdig prev eh (fx> kcd 0))
          (list seq epoch tenant kcd hstat pdig prev eh detail)
          #f))
      #f)))

(def (%read-file-lines (path : :string))
  (if (not (host-storage-file-exists? path))
    '()
    (host-storage-call-with-input-file path
      (lambda (port)
        (let loop ((acc '()))
          (let ((line (read-line port)))
            (if (eof-object? line)
              (reverse acc)
              (if (> (string-length line) 0)
                (loop (cons line acc))
                (loop acc)))))))))

(def (%ensure-dir! (dir : :string))
  (unless (host-storage-file-exists? dir)
    (host-storage-create-directory* dir)))

(def (%active-audit-path (dir : :string))
  (host-storage-path-expand "emmu-audit.jsonl" dir))

(def (%rotated-audit-path (dir : :string))
  (host-storage-path-expand "emmu-audit.jsonl.1" dir))
