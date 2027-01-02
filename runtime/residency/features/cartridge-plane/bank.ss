;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Algebraic GDN State Cartridge Control Plane, Double-Sealed Cross-PID
;;; Persistence, Tail-Resumptive Effect Handler & Content-Addressed Bank
;;; (`runtime/residency/features/cartridge-plane/bank.ss`).
;;;
;;; Pure runtime owner with zero `server/` imports and zero raw mutexes.

(import :std/sync/atomic
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops
                 u32->hex8 f32vector->hex-be hex-be->f32vector)
        (only-in :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
                 fnv64-string)
        :tao3k/kontinuum/runtime/residency/gdn-algebraic-cartridge
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-output-file host-storage-delete-file host-storage-file-exists? host-storage-read-file-string host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid))

(export +gdn-cartridge-disk-schema+
        +emmu-effect-mount-cartridge+
        gdn-cartridge-bank-rec
        gdn-cartridge-bank-rec?
        save-gdn-cartridge-disk!
        load-gdn-cartridge-disk!
        make-gdn-cartridge-bank
        bank-register-cartridge!
        bank-get-cartridge
        bank-compose-order!
        bank-telemetry-snapshot
        make-cartridge-mount-effect-handler
        cartridge-bank-tmp-cleanup-fault-count
        reset-cartridge-bank-tmp-cleanup-fault-count! cartridge-plane-bank-fault-count reset-cartridge-plane-bank-fault-count!)
(def *cartridge-plane-bank-fault-count* (make-atomic-fxbox 0)) (def (cartridge-plane-bank-fault-count) => :fixnum (atomic-fxbox-ref *cartridge-plane-bank-fault-count* (memory-order acquire))) (def (reset-cartridge-plane-bank-fault-count!) => :void (atomic-fxbox-set! *cartridge-plane-bank-fault-count* 0 (memory-order release)) (void)) (def (%cartridge-plane-bank-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *cartridge-plane-bank-fault-count* 1 (memory-order relaxed)) #f)

(def +gdn-cartridge-disk-schema+ "kontinuum.gdn-algebraic-cartridge.v1")
(def +emmu-effect-mount-cartridge+ 'emmu/mount-cartridge)

(def (%hex32 (w : :integer)) => :string (u32->hex8 w))
(def (%f32vector->hex (v : :f32vector)) => :string (f32vector->hex-be v))
(def (%hex->f32vector (s : :string) (expected-len : :fixnum)) (hex-be->f32vector s expected-len))

(def (%outer-cartridge-payload cid dtag pseal nh dk dv tcnt reset? lin cseal ahex bhex) => :string
  (let ((lstr (let lp ((xs lin) (f? #t) (acc ""))
                (if (null? xs) acc
                  (lp (cdr xs) #f (if f? (car xs) (string-append acc "," (car xs))))))))
    (string-append
      +gdn-cartridge-disk-schema+ "|" cid "|"
      (number->string dtag) "|" pseal "|"
      (number->string nh) "|" (number->string dk) "|" (number->string dv) "|"
      (number->string tcnt) "|" (if reset? "1" "0") "|"
      lstr "|" cseal "|" ahex "|" bhex)))

;; Save algebraic cartridge to disk with exact IEEE-754 hex (`0-ULP`) & double FNV-64 seal.
(def (save-gdn-cartridge-disk! cart (out-path : :string))
  (if (or (not (gdn-algebraic-cartridge? cart)) (fx= (string-length out-path) 0))
    (values #f 400 (hash ("error" "invalid-cartridge-or-path")))
    (let ((d (gdn-cartridge-domain-tag cart))
          (s (gdn-cartridge-policy-seal cart)))
      (let-values (((ok? code rep) (verify-gdn-cartridge-integrity cart d s)))
        (if (not ok?)
          (values #f code rep)
          (let* ((cid   (gdn-cartridge-id cart))
                 (nh    (gdn-cartridge-n-heads cart))
                 (dk    (gdn-cartridge-dk cart))
                 (dv    (gdn-cartridge-dv cart))
                 (tcnt  (gdn-cartridge-token-count cart))
                 (rst?  (gdn-cartridge-has-hard-reset? cart))
                 (lin   (gdn-cartridge-lineage-ids cart))
                 (cseal (gdn-cartridge-content-seal cart))
                 (ahex  (%f32vector->hex (gdn-cartridge-a-f32 cart)))
                 (bhex  (%f32vector->hex (gdn-cartridge-b-f32 cart)))
                 (outer (tl-hex64 (fnv64-string
                                    (%outer-cartridge-payload
                                      cid d s nh dk dv tcnt rst? lin cseal ahex bhex))))
                 (doc   (hash ("schema"           +gdn-cartridge-disk-schema+)
                              ("cartridge_id"     cid)
                              ("domain_tag"       d)
                              ("policy_seal"      s)
                              ("n_heads"          nh)
                              ("dk"               dk)
                              ("dv"               dv)
                              ("token_count"      tcnt)
                              ("has_hard_reset"   rst?)
                              ("lineage_ids"      lin)
                              ("content_seal"     cseal)
                              ("a_f32_hex"        ahex)
                              ("b_f32_hex"        bhex)
                              ("outer_fnv64_seal" outer))))
            (%cart-write-atomic-string! out-path (tl-canonical-json doc))
            (values #t 200 (hash ("path"             out-path)
                                 ("cartridge_id"     cid)
                                 ("content_seal"     cseal)
                                 ("outer_fnv64_seal" outer)
                                 ("f32_bytes"        (gdn-cartridge-f32-bytes nh dk dv))))))))))

(def %cart-atomic-seq (make-atomic-fxbox 0))
(def %cartridge-bank-tmp-cleanup-faults (make-atomic-fxbox 0))
(def (cartridge-bank-tmp-cleanup-fault-count) => :fixnum
  (atomic-fxbox-ref %cartridge-bank-tmp-cleanup-faults (memory-order acquire)))
(def (reset-cartridge-bank-tmp-cleanup-fault-count!) => :void
  (atomic-fxbox-set! %cartridge-bank-tmp-cleanup-faults 0 (memory-order release)) (void))

(def (%cart-write-atomic-string! (out-path : :string) (payload : :string))
  (let* ((seq (fx+ 1 (atomic-fxbox-fetch-add! %cart-atomic-seq 1 (memory-order acquire-release))))
         (tmp (string-append out-path ".cart." (number->string (host-process-current-pid)) "."
                             (number->string seq) ".tmp"))
         (renamed? #f))
    (try
      (host-storage-call-with-output-file (list path: tmp create: 'maybe truncate: #t)
        (lambda (p)
          (display payload p)
          (force-output p)))
      (host-storage-rename-file tmp out-path)
      (set! renamed? #t)
      (finally
        (unless renamed?
          (with-catch
            (lambda (_e)
              (atomic-fxbox-fetch-add! %cartridge-bank-tmp-cleanup-faults 1 (memory-order relaxed))
              (void))
            (lambda () (when (host-storage-file-exists? tmp) (host-storage-delete-file tmp)))))))))

(def +gdn-cartridge-top-keys+
  '("schema" "cartridge_id" "domain_tag" "policy_seal" "n_heads" "dk" "dv"
    "token_count" "has_hard_reset" "lineage_ids" "content_seal"
    "a_f32_hex" "b_f32_hex" "outer_fnv64_seal"))

(def (%verify-cartridge-top-keys doc) => :boolean
  (if (and (hash-table? doc)
           (fx= (hash-length doc) (length +gdn-cartridge-top-keys+))
           (let lp ((ks (hash-keys doc)))
             (cond ((null? ks) #t)
                   ((and (string? (car ks)) (member (car ks) +gdn-cartridge-top-keys+))
                    (lp (cdr ks)))
                   (else #f))))
    #t
    #f))

(def (%all-nonempty-strings? xs) => :boolean
  (if (and (list? xs)
           (let lp ((r xs))
             (cond ((null? r) #t)
                   ((and (string? (car r)) (fx> (string-length (car r)) 0))
                    (lp (cdr r)))
                   (else #f))))
    #t
    #f))

;; Fail-closed cross-PID reload (`404` missing, `422` corrupt/tampered, `403` tenant/policy).
;; Enforces exact 14-key schema allowlist, whole-document canonical raw-byte parity
;; `(string=? raw (tl-canonical-json doc))`, and double FNV-64 sealing (ADR-0182).
(def (load-gdn-cartridge-disk! (in-path : :string) expected-domain expected-policy-seal)
  (cond
   ((fx= (string-length in-path) 0)
    (values #f 400 (hash ("error" "empty-cartridge-path"))))
   ((not (and (integer? expected-domain) (> expected-domain 0)
              (string? expected-policy-seal) (> (string-length expected-policy-seal) 0)))
    (values #f 400 (hash ("error" "invalid-expected-policy-binding"))))
   ((not (host-storage-file-exists? in-path))
    (values #f 404 (hash ("error" "cartridge-not-found") ("path" in-path))))
   (else
    (let* ((raw (with-catch %cartridge-plane-bank-record-fault-false! (lambda () (host-storage-read-file-string in-path))))
           (doc (and (string? raw) (tl-parse-json raw))))
      (if (not (and doc (%verify-cartridge-top-keys doc)))
        (values #f 422 (hash ("error" "corrupt-cartridge-json") ("path" in-path)))
        (let ((sch   (hash-get doc "schema"))
              (cid   (hash-get doc "cartridge_id"))
              (d     (hash-get doc "domain_tag"))
              (s     (hash-get doc "policy_seal"))
              (nh    (hash-get doc "n_heads"))
              (dk    (hash-get doc "dk"))
              (dv    (hash-get doc "dv"))
              (tcnt  (hash-get doc "token_count"))
              (rst?  (hash-get doc "has_hard_reset"))
              (lin   (hash-get doc "lineage_ids"))
              (cseal (hash-get doc "content_seal"))
              (ahex  (hash-get doc "a_f32_hex"))
              (bhex  (hash-get doc "b_f32_hex"))
              (outer (hash-get doc "outer_fnv64_seal")))
          (if (not (and (equal? sch +gdn-cartridge-disk-schema+)
                        (string? cid) (integer? d) (exact? d) (string? s)
                        (fixnum? nh) (fixnum? dk) (fixnum? dv)
                        (integer? tcnt) (exact? tcnt) (>= tcnt 0) (boolean? rst?)
                        (%all-nonempty-strings? lin)
                        (string? cseal) (string? ahex) (string? bhex)
                        (string? outer)))
            (values #f 422 (hash ("error" "invalid-cartridge-schema") ("path" in-path)))
            (if (not (string=? raw (tl-canonical-json doc)))
              (values #f 422 (hash ("error" "cartridge-canonical-parity-mismatch") ("path" in-path)))
              (let ((exp-outer (tl-hex64 (fnv64-string
                                           (%outer-cartridge-payload
                                             cid d s nh dk dv tcnt rst? lin cseal ahex bhex)))))
                (if (not (string=? outer exp-outer))
                  (values #f 422 (hash ("error" "cartridge-outer-seal-mismatch") ("path" in-path)))
                  (let ((af (%hex->f32vector ahex (fx* nh (fx* dk dk))))
                        (bf (%hex->f32vector bhex (fx* nh (fx* dk dv)))))
                    (if (not (and af bf))
                      (values #f 422 (hash ("error" "corrupt-cartridge-hex-payload") ("path" in-path)))
                      (let ((cart (make-gdn-algebraic-cartridge-rec
                                    cid d s nh dk dv tcnt rst? af bf lin cseal)))
                        (let-values (((vok vcode vrep)
                                      (verify-gdn-cartridge-integrity
                                        cart expected-domain expected-policy-seal)))
                          (if vok
                            (values #t 200 cart)
                            (values #f vcode vrep))))))))))))))))

;; Actor-Fanout mutex-guarded content-addressed Algebraic Cartridge Bank.
;; Stores atomic precompiled modules and FIFO-caches composed order permutations.
(defstruct gdn-cartridge-bank-rec
  (mtx max-composed atomic-ht comp-ht comp-order-b
   atomic-hits-b comp-hits-b comp-misses-b tokens-avoided-b evictions-b)
  final: #t)

(def (make-gdn-cartridge-bank max-composed: (max-c 64))
  (unless (and (fixnum? max-c) (fx>= max-c 1))
    (error "make-gdn-cartridge-bank: max-composed must be >= 1" max-c))
  (make-gdn-cartridge-bank-rec
    (make-completion-fifo-gate 'gdn-cartridge-bank)
    max-c
    (make-hash-table)
    (make-hash-table)
    (make-atomic-box '())
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)))

(def (%with-bank-lock (b : gdn-cartridge-bank-rec) thunk)
  (with-completion-fifo-gate (gdn-cartridge-bank-rec-mtx b) (thunk)))

(def (%order-cache-key (dtag : :integer) (pseal : :string) (ids : :list)) => :string
  (let ((joined (let lp ((xs ids) (f? #t) (acc ""))
                  (if (null? xs) acc
                    (lp (cdr xs) #f (if f? (car xs) (string-append acc "," (car xs))))))))
    (string-append (number->string dtag) "|" pseal "|" joined)))

;; Register verified atomic module cartridge into bank.
;; Rejects tampered cartridges (`422`) and cross-tenant overwrite (`403`).
(def (bank-register-cartridge! (bank : gdn-cartridge-bank-rec) cart)
  (if (not (gdn-algebraic-cartridge? cart))
    (values #f 400 (hash ("error" "not-a-gdn-cartridge")))
    (let ((cid (gdn-cartridge-id cart))
          (d   (gdn-cartridge-domain-tag cart))
          (s   (gdn-cartridge-policy-seal cart)))
      (let-values (((ok? code rep) (verify-gdn-cartridge-integrity cart d s)))
        (if (not ok?)
          (values #f code rep)
          (%with-bank-lock bank
            (lambda ()
              (let* ((aht (gdn-cartridge-bank-rec-atomic-ht bank))
                     (prev (hash-get aht cid)))
                (if (and prev (not (= (gdn-cartridge-domain-tag prev) d)))
                  (values #f 403 (hash ("error" "cross-tenant-cartridge-overwrite-denied")
                                       ("cartridge_id" cid)))
                  (begin
                    (hash-put! aht cid cart)
                    (values #t 200 (hash ("registered"   #t)
                                         ("cartridge_id" cid)
                                         ("domain_tag"   d)
                                         ("token_count"  (gdn-cartridge-token-count cart))
                                         ("content_seal" (gdn-cartridge-content-seal cart))))))))))))))

(def (bank-get-cartridge (bank : gdn-cartridge-bank-rec) (cid : :string)
                         expected-domain expected-policy-seal)
  (let ((c (%with-bank-lock bank
             (lambda () (hash-get (gdn-cartridge-bank-rec-atomic-ht bank) cid)))))
    (if (not c)
      (values #f 404 (hash ("error" "cartridge-not-found") ("cartridge_id" cid)))
      (let-values (((ok? code rep)
                    (verify-gdn-cartridge-integrity c expected-domain expected-policy-seal)))
        (if ok? (values #t 200 c) (values #f code rep))))))

(def (%bank-cache-put! (bank : gdn-cartridge-bank-rec) (key : :string) entry)
  (let* ((cht (gdn-cartridge-bank-rec-comp-ht bank))
         (ob  (gdn-cartridge-bank-rec-comp-order-b bank))
         (cap (gdn-cartridge-bank-rec-max-composed bank)))
    (unless (hash-key? cht key)
      (let ev ((ord (atomic-box-ref ob (memory-order acquire))))
        (if (and (fx>= (hash-length cht) cap) (pair? ord))
          (begin
            (hash-remove! cht (car ord))
            (atomic-fxbox-fetch-add! (gdn-cartridge-bank-rec-evictions-b bank) 1 (memory-order relaxed))
            (ev (cdr ord)))
          (atomic-box-update! ob (lambda (_cur) (append ord (list key)))))))
    (hash-put! cht key entry)))

;; Compose ANY non-prefix ordered list of registered atomic module cartridges
;; (e.g. `'("sys" "doc-b" "doc-a")`) with ZERO token re-prefill!
;; Returns `(values ok? code cartridge-or-error meta-hash)`.
(def (bank-compose-order! (bank : gdn-cartridge-bank-rec)
                          (module-ids : :list)
                          req-domain req-policy-seal
                          strategy: (strat 'tree)
                          slab-pool: (slab-pool #f))
  (cond
   ((or (not (list? module-ids)) (null? module-ids)
        (let lp ((xs module-ids))
          (cond ((null? xs) #f)
                ((not (and (string? (car xs)) (> (string-length (car xs)) 0))) #t)
                (else (lp (cdr xs))))))
    (values #f 400 (hash ("error" "invalid-module-id-list")) #f))
   ((not (and (integer? req-domain) (> req-domain 0)
              (string? req-policy-seal) (> (string-length req-policy-seal) 0)))
    (values #f 400 (hash ("error" "invalid-domain-or-policy-seal")) #f))
   ((not (or (eq? strat 'tree) (eq? strat 'linear)))
    (values #f 400 (hash ("error" "invalid-compose-strategy")) #f))
   (else
    (let* ((ckey (%order-cache-key req-domain req-policy-seal module-ids))
           (hit  (%with-bank-lock bank
                   (lambda ()
                     (let ((e (hash-get (gdn-cartridge-bank-rec-comp-ht bank) ckey)))
                       (when e
                         (let ((hb (gdn-cartridge-bank-rec-comp-hits-b bank))
                               (tb (gdn-cartridge-bank-rec-tokens-avoided-b bank))
                               (tc (gdn-cartridge-token-count (car e))))
                           (atomic-fxbox-fetch-add! hb 1 (memory-order relaxed))
                           (atomic-fxbox-fetch-add! tb tc (memory-order relaxed))))
                       e)))))
      (if hit
        (let ((cm (car hit)) (depth (cdr hit)))
          (values #t 200 cm
                  (hash ("cache_hit"              #t)
                        ("strategy"               strat)
                        ("tree_depth"             depth)
                        ("cartridge_id"           (gdn-cartridge-id cm))
                        ("content_seal"           (gdn-cartridge-content-seal cm))
                        ("token_count"            (gdn-cartridge-token-count cm))
                        ("tokens_avoided_prefill" (gdn-cartridge-token-count cm))
                        ("lineage_ids"            (gdn-cartridge-lineage-ids cm)))))
        ;; Resolve & authenticate every atomic module outside heavy matrix multiply.
        (let res-lp ((ids module-ids) (acc '()))
          (if (pair? ids)
            (let-values (((ok? code c-or-e)
                          (bank-get-cartridge bank (car ids) req-domain req-policy-seal)))
              (if (not ok?)
                (values #f code c-or-e #f)
                (res-lp (cdr ids) (cons c-or-e acc))))
            (let ((ordered (reverse acc)))
              (let-values (((cok ccode cm depth)
                            (if (eq? strat 'tree)
                              (compose-gdn-cartridges-tree-fanout! ordered slab-pool: slab-pool)
                              (let-values (((lo lc lm)
                                            (compose-gdn-cartridges-list ordered slab-pool: slab-pool)))
                                (values lo lc lm (max 0 (- (length ordered) 1)))))))
                (if (not cok)
                  (values #f ccode cm #f)
                  (let ((tc (gdn-cartridge-token-count cm))
                        (ac (length ordered)))
                    (%with-bank-lock bank
                      (lambda ()
                        (let ((ahb (gdn-cartridge-bank-rec-atomic-hits-b bank))
                              (cmb (gdn-cartridge-bank-rec-comp-misses-b bank))
                              (tb  (gdn-cartridge-bank-rec-tokens-avoided-b bank)))
                          (atomic-fxbox-fetch-add! ahb ac (memory-order relaxed))
                          (atomic-fxbox-fetch-add! cmb 1 (memory-order relaxed))
                          (atomic-fxbox-fetch-add! tb tc (memory-order relaxed)))
                        (%bank-cache-put! bank ckey (cons cm depth))))
                    (values #t 200 cm
                            (hash ("cache_hit"              #f)
                                  ("strategy"               strat)
                                  ("tree_depth"             depth)
                                  ("atomic_modules_reused"  ac)
                                  ("cartridge_id"           (gdn-cartridge-id cm))
                                  ("content_seal"           (gdn-cartridge-content-seal cm))
                                  ("token_count"            tc)
                                  ("tokens_avoided_prefill" tc)
                                  ("lineage_ids"            (gdn-cartridge-lineage-ids cm)))))))))))))))

(def (bank-telemetry-snapshot (bank : gdn-cartridge-bank-rec))
  (%with-bank-lock bank
    (lambda ()
      (let* ((aht (gdn-cartridge-bank-rec-atomic-ht bank))
             (cht (gdn-cartridge-bank-rec-comp-ht bank))
             (ab  (let lp ((ks (hash-keys aht)) (sum 0))
                    (if (null? ks) sum
                      (let ((c (hash-get aht (car ks))))
                        (lp (cdr ks)
                            (+ sum (gdn-cartridge-f32-bytes
                                     (gdn-cartridge-n-heads c)
                                     (gdn-cartridge-dk c)
                                     (gdn-cartridge-dv c))))))))
             (cb  (let lp ((ks (hash-keys cht)) (sum 0))
                    (if (null? ks) sum
                      (let ((c (car (hash-get cht (car ks)))))
                        (lp (cdr ks)
                            (+ sum (gdn-cartridge-f32-bytes
                                     (gdn-cartridge-n-heads c)
                                     (gdn-cartridge-dk c)
                                     (gdn-cartridge-dv c)))))))))
        (hash ("atomic_count"           (hash-length aht))
              ("composed_cached_count"  (hash-length cht))
              ("max_composed"           (gdn-cartridge-bank-rec-max-composed bank))
              ("atomic_bytes"           ab)
              ("composed_bytes"         cb)
              ("atomic_hits"            (atomic-fxbox-ref (gdn-cartridge-bank-rec-atomic-hits-b bank) (memory-order acquire)))
              ("composed_cache_hits"    (atomic-fxbox-ref (gdn-cartridge-bank-rec-comp-hits-b bank) (memory-order acquire)))
              ("composed_cache_misses"  (atomic-fxbox-ref (gdn-cartridge-bank-rec-comp-misses-b bank) (memory-order acquire)))
              ("tokens_avoided_prefill" (atomic-fxbox-ref (gdn-cartridge-bank-rec-tokens-avoided-b bank) (memory-order acquire)))
              ("evictions"              (atomic-fxbox-ref (gdn-cartridge-bank-rec-evictions-b bank) (memory-order acquire)))
              ("tmp_cleanup_faults"     (cartridge-bank-tmp-cleanup-fault-count)))))))

;; Koka-style zero-capture tail-resumptive handler for `'emmu/mount-cartridge` (`ADR-0129`).
;; Payload: `(list module-ids s-f32 req-domain req-policy-seal)` or with trailing `commit?`.
(def (make-cartridge-mount-effect-handler (bank : gdn-cartridge-bank-rec)
                                          strategy: (strat 'tree)
                                          slab-pool: (slab-pool #f))
  (cons +emmu-effect-mount-cartridge+
        (make-tail-effect-handler
          (lambda (payload)
            (let* ((mids    (list-ref payload 0))
                   (sf32    (list-ref payload 1))
                   (rdom    (list-ref payload 2))
                   (rseal   (list-ref payload 3))
                   (commit? (if (>= (length payload) 5) (list-ref payload 4) #t)))
              (let-values (((cok ccode cm cmeta)
                            (bank-compose-order! bank mids rdom rseal
                                                 strategy: strat slab-pool: slab-pool)))
                (if (not cok)
                  (let ((err (hash-copy cm)))
                    (hash-put! err "ok" #f)
                    (hash-put! err "status" ccode)
                    (hash-put! err "state_mutated" #f)
                    err)
                  (let-values (((mok mcode mrep)
                                (apply-gdn-cartridge-to-state!
                                  cm sf32 rdom rseal commit?: commit? slab-pool: slab-pool)))
                    (let ((out (hash-copy mrep)))
                      (hash-put! out "ok" mok)
                      (hash-put! out "status" mcode)
                      (hash-put! out "cache_hit" (hash-get cmeta "cache_hit"))
                      (hash-put! out "tree_depth" (hash-get cmeta "tree_depth"))
                      (hash-put! out "tokens_avoided_prefill"
                                 (hash-get cmeta "tokens_avoided_prefill"))
                      out)))))))))

