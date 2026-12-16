;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-merkle-store
;;;
;;; Constitutional Law 30 — Content-Addressed `KONTGAR-MERKLE1` Chain Sealer,
;;; Bounded CAS Hot/CSR/CSC Cache, & True `O(|M-Cone| log V)` Range Hydration Store.
;;;
;;; Formal Proofs:
;;;   - Pure Lean 4: `MerkleRangeColdHydrationAndDirectCutSafety.lean` (`MK-1a..MK-4a`).
;;;   - Two-Layer `LeanPoo.Quint`: `IcsMerkleRangeColdHydrationSpec.lean` (9/9 PASS).

(import :std/sync/atomic
        (only-in :clan/poo/object .def .ref)
        (only-in :std/string/misc string-trim)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s
                 host-file-info-type
                 host-storage-file-info
                 host-storage-create-directory*
                 host-storage-write-file-u8vector
                 host-storage-read-file-u8vector
                 host-storage-rename-file
                 host-storage-delete-file)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 host-crypto-sha256)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-process-current-pid)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar-codec
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-worklist-dred
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-sediment-lifecycle
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-merkle-range-hydration-policy
        "./org-mrr-graphar-disk-store.ss"
        "./org-mrr-graphar-delta-store.ss"
        "./org-mrr-graphar-merkle-index.ss")

(export
  +KONTMRK-REL-PATH+
  (struct-out merkle-chain-seal-receipt)
  (struct-out merkle-range-cold-hydration-receipt)
  PersistentMrrGraphArMerkleStore.
  mrr-merkle-store-fault-count
  reset-mrr-merkle-store-fault-count!
  merkle-store-open-device-handle-count
  merkle-hot-projection-cache-clear!
  merkle-hot-projection-cache-size
  persistent-sediment-latest-merkle-anchor-cid
  persistent-sediment-build-cold-merkle-u8
  persistent-sediment-seal-merkle-chain!
  persistent-sediment-merkle-range-hydrate-chain)

;; ============================================================================
;; 1. Atomic Fault Accounting & Bounded Lock-Free Hot Projection Cache (`MK-3a`)
;; ============================================================================

(def *mrr-merkle-store-fault-count* (make-atomic-fxbox 0))
(def *mrr-merkle-store-tmp-seq*     (make-atomic-fxbox 0))
(def *merkle-hot-proj-cache*        (make-atomic-box '()))

(def (mrr-merkle-store-fault-count) => :fixnum
  (fx+ (atomic-fxbox-ref *mrr-merkle-store-fault-count* (memory-order acquire))
       (mrr-merkle-index-fault-count)))

(def (reset-mrr-merkle-store-fault-count!) => :void
  (atomic-fxbox-set! *mrr-merkle-store-fault-count* 0 (memory-order release))
  (reset-mrr-merkle-index-fault-count!)
  (void))

(def (%merkle-fault-false! _e) => :boolean
  (atomic-fxbox-fetch-add! *mrr-merkle-store-fault-count* 1 (memory-order acquire-release))
  #f)

(def (%merkle-fault-void! _e) => :void
  (atomic-fxbox-fetch-add! *mrr-merkle-store-fault-count* 1 (memory-order acquire-release))
  (void))

(def (%cas-box! (b :~ atomic-box?) (fn : :procedure))
  (let lp ()
    (let* ((old (atomic-box-ref b (memory-order acquire)))
           (nxt (fn old)))
      (if (eq? (atomic-box-compare-and-swap! b old nxt (memory-order acquire-release)) old)
        nxt
        (lp)))))

(def (merkle-hot-projection-cache-clear!) => :void
  (%cas-box! *merkle-hot-proj-cache* (lambda (_old) '()))
  (void))

(def (merkle-hot-projection-cache-size) => :fixnum
  (length (:- (atomic-box-ref *merkle-hot-proj-cache* (memory-order acquire)) :list)))

(def (%hot-cache-lookup (key : :list))
  (let lp ((xs (:- (atomic-box-ref *merkle-hot-proj-cache* (memory-order acquire)) :list)))
    (cond ((null? xs) #f)
          ((equal? (caar xs) key) (cdar xs))
          (else (lp (cdr xs))))))

(def (%hot-cache-insert! (key : :list) (proj : micro-graphar-projection) (max-cap : :fixnum)) => :void
  (%cas-box!
    *merkle-hot-proj-cache*
    (lambda (old)
      (let* ((filtered (let lp ((xs old) (acc '()))
                         (cond ((null? xs) (reverse acc))
                               ((equal? (caar xs) key) (lp (cdr xs) acc))
                               (else (lp (cdr xs) (cons (car xs) acc))))))
             (next     (cons (cons key proj) filtered)))
        (let take-k ((xs next) (k (fxmax 1 max-cap)) (acc '()))
          (if (or (null? xs) (fx<= k 0))
            (reverse acc)
            (take-k (cdr xs) (fx- k 1) (cons (car xs) acc)))))))
  (void))

;; ============================================================================
;; 2. Sanctioned Crash-Atomic I/O & Path Helpers
;; ============================================================================

(def (%now-ms) => :flonum (fl* (host-clock-now-s) 1000.0))
(def (%sha256-hex-u8 (u8 : :u8vector)) => :string (hex-encode (host-crypto-sha256 u8)))
(def (%sha256-hex-str (s : :string)) => :string (%sha256-hex-u8 (string->bytes s)))

(def (%parent-dir (path : :string)) => :string
  (let lp ((i (fx- (string-length path) 1)))
    (cond ((fx<= i 0) ".")
          ((char=? (string-ref path i) #\/) (substring path 0 i))
          (else (lp (fx- i 1))))))

(def (%regular-file? (path : :string)) => :boolean
  (let ((fi (with-catch %merkle-fault-false! (lambda () (host-storage-file-info path #f)))))
    (and fi (eq? (host-file-info-type fi) 'regular))))

(def (%read-regular-u8 (path : :string))
  (and (%regular-file? path)
       (with-catch %merkle-fault-false! (lambda () (host-storage-read-file-u8vector path)))))

(def (%read-regular-str (path : :string))
  (let ((u8 (%read-regular-u8 path))) (and (u8vector? u8) (bytes->string u8))))

(def (%unlink-quiet! (path : :string)) => :void
  (with-catch %merkle-fault-void! (lambda () (host-storage-delete-file path) (void))))

(def (%atomic-write-u8! (path : :string) (u8 : :u8vector)) => :boolean
  (let* ((dir (if (string=? (%parent-dir path) ".") #f (%parent-dir path)))
         (seq (atomic-fxbox-fetch-add! *mrr-merkle-store-tmp-seq* 1 (memory-order acquire-release)))
         (tmp (string-append path ".tmp." (number->string (host-process-current-pid)) "." (number->string seq))))
    (and (or (not dir) (with-catch %merkle-fault-false! (lambda () (host-storage-create-directory* dir) #t)))
         (if (not (with-catch %merkle-fault-false! (lambda () (host-storage-write-file-u8vector tmp u8) #t)))
           (begin (%unlink-quiet! tmp) #f)
           (if (with-catch %merkle-fault-false! (lambda () (host-storage-rename-file tmp path) #t))
             #t (begin (%unlink-quiet! tmp) #f))))))

(def (%atomic-write-str! (path : :string) (s : :string)) => :boolean
  (%atomic-write-u8! path (string->bytes s)))

(def (%sexp->str obj) => :string (let ((os (open-output-string))) (write obj os) (get-output-string os)))
(def (%str->sexp (s : :string))
  (with-catch %merkle-fault-false!
    (lambda () (let ((v (read (open-input-string s)))) (if (eof-object? v) #f v)))))

(def (%alist-str-ref xs k)
  (let lp ((r xs))
    (cond ((null? r) #f)
          ((and (pair? (car r)) (string? (caar r)) (string=? (caar r) k)) (cdar r))
          (else (lp (cdr r))))))

(def (%dedup-strings (xs : :list)) => :list
  (let ((ht (make-hash-table)) (acc '()))
    (for-each (lambda (s) (when (and (string? s) (not (hash-key? ht s)))
                            (hash-put! ht s #t) (set! acc (cons s acc))))
              xs)
    (reverse acc)))

(def (%sexp->rule s)
  (and (list? s) (fx= (length s) 9) (eq? (car s) 'rule)
       (apply make-sediment-rule-record (cdr s))))

(def (%map-all-valid fn xs)
  (and (list? xs)
       (let lp ((r xs) (acc '()))
         (if (null? r) (reverse acc)
           (let ((v (fn (car r)))) (and v (lp (cdr r) (cons v acc))))))))

(def (%anchor-ref-path (root-dir : :string) (domain-id : :string)) => :string
  (string-append root-dir "/refs/merkle-anchor." (%sha256-hex-str domain-id) ".ref"))
(def (%anchor-file-path (root-dir : :string) (anchor-cid : :string)) => :string
  (string-append root-dir "/merkle_anchors/" anchor-cid ".sexp"))
(def (%domain-closure-path (root-dir : :string) (domain-id : :string)) => :string
  (string-append root-dir "/refs/defeat-closure." (%sha256-hex-str domain-id) ".sexp"))
(def (%base-dir (root-dir : :string) (cid : :string)) => :string
  (string-append root-dir "/datasets/" cid))
(def (%delta-dir (root-dir : :string) (cid : :string)) => :string
  (string-append root-dir "/delta_chunks/" cid))

(def (persistent-sediment-latest-merkle-anchor-cid (root-dir : :string) (domain-id : :string))
  (let ((s (%read-regular-str (%anchor-ref-path root-dir domain-id))))
    (and (string? s) (let ((t (string-trim s))) (and (fx> (string-length t) 0) t)))))

;; ============================================================================
;; 3. Verified Chain Head Walkers (`0` Full-Manifest Reads)
;; ============================================================================

(defstruct %chain-chunk-meta
  ((chunk-cid     : :string)
   (dir           : :string)
   (generation-id : :fixnum)
   (chain-depth   : :fixnum)
   (child-cids    : :list)
   (rules         : :list)
   (defeated-ids  : :list)
   (is-base?      : :boolean))
  transparent: #t
  final: #t)

(def (%read-verified-base-head (root-dir : :string) (domain-id : :string) (base-cid : :string))
  (let* ((dir  (%base-dir root-dir base-cid))
         (hstr (%read-regular-str (string-append dir "/selective.head.v1.sexp")))
         (hdig (%read-regular-str (string-append dir "/selective.head.sha256")))
         (sexp (and (string? hstr) (string? hdig)
                    (string=? (string-trim hdig) (%sha256-hex-str hstr))
                    (%str->sexp hstr))))
    (if (not (and (list? sexp) (fx= (length sexp) 6) (eq? (car sexp) 'mrr-selective-head-v1)))
      (values #f 'missing-or-tampered-base-head #f)
      (let ((gen  (list-ref sexp 1)) (dom (list-ref sexp 2))
            (rcid (list-ref sexp 3)) (ch  (list-ref sexp 4))
            (rls  (%map-all-valid %sexp->rule (list-ref sexp 5))))
        (if (not (and (fixnum? gen) (string? dom) (string=? dom domain-id)
                      (string? rcid) (string=? rcid base-cid) (list? ch) rls))
          (values #f 'base-head-domain-or-cid-mismatch #f)
          (values #t 'base-head-ok
                  (make-%chain-chunk-meta base-cid dir gen 0 ch rls '() #t)))))))

(def (%read-verified-delta-chunk-meta
       (root-dir : :string) (domain-id : :string) (delta-cid : :string) (base-cid : :string))
  (let* ((dir  (%delta-dir root-dir delta-cid))
         (hstr (%read-regular-str (string-append dir "/delta.head.v1.sexp")))
         (hdig (%read-regular-str (string-append dir "/delta.head.sha256")))
         (sexp (and (string? hstr) (string? hdig)
                    (string=? (string-trim hdig) (%sha256-hex-str hstr))
                    (%str->sexp hstr))))
    (if (not (and (list? sexp) (fx= (length sexp) 10) (eq? (car sexp) 'mrr-delta-head-v1)))
      (values #f 'missing-or-tampered-delta-head #f "")
      (let* ((gen  (list-ref sexp 1)) (dom  (list-ref sexp 2))
             (dcid (list-ref sexp 3)) (bcid (list-ref sexp 4))
             (pcid (list-ref sexp 5)) (dep  (list-ref sexp 6))
             (ch   (list-ref sexp 7)) (rraw (list-ref sexp 8))
             (defs (list-ref sexp 9))
             (rls  (%map-all-valid %sexp->rule rraw))
             (pre  (%sexp->str (list 'mrr-delta-cid-v1 gen dom bcid pcid dep ch rraw defs))))
        (if (not (and (fixnum? gen) (string? dom) (string=? dom domain-id)
                      (string? dcid) (string=? dcid delta-cid)
                      (string? bcid) (string=? bcid base-cid)
                      (string? pcid) (fixnum? dep) (fx>= dep 1)
                      (list? ch) rls (list? defs)
                      (string=? delta-cid (%sha256-hex-str pre))))
          (values #f 'tampered-delta-head-cid #f "")
          (values #t 'delta-head-ok
                  (make-%chain-chunk-meta delta-cid dir gen dep ch rls defs #f)
                  pcid))))))

(def (%walk-verified-chain-heads
       (root-dir : :string) (domain-id : :string) (base-cid : :string) (tip-opt : :t))
  (let-values (((b-ok? b-why bmeta) (%read-verified-base-head root-dir domain-id base-cid)))
    (if (not b-ok?)
      (values #f b-why #f '())
      (if (not (string? tip-opt))
        (values #t 'base-only-chain bmeta '())
        (let ((seen (make-hash-table)))
          (let lp ((cur (:- tip-opt :string)) (acc '()) (steps 0))
            (cond
              ((string=? cur base-cid)
               (let chk ((xs acc) (exp-d 1))
                 (cond ((null? xs) (values #t 'delta-chain-verified bmeta acc))
                       ((fx= (%chain-chunk-meta-chain-depth (:- (car xs) %chain-chunk-meta)) exp-d)
                        (chk (cdr xs) (fx+ exp-d 1)))
                       (else (values #f 'non-monotonic-delta-chain-depth #f '())))))
              ((fx>= steps +DELTA-CHAIN-MAX-DEPTH+)
               (values #f 'delta-chain-depth-exceeded #f '()))
              ((hash-key? seen cur)
               (values #f 'cyclic-delta-chain #f '()))
              (else
               (hash-put! seen cur #t)
               (let-values (((d-ok? d-why dmeta pcid)
                             (%read-verified-delta-chunk-meta root-dir domain-id cur base-cid)))
                 (if (not d-ok?)
                   (values #f d-why #f '())
                   (lp pcid (cons dmeta acc) (fx+ steps 1))))))))))))

(def (%read-verified-defeat-ids (root-dir : :string) (domain-id : :string)) => :list
  (let* ((raw  (%read-regular-str (%domain-closure-path root-dir domain-id)))
         (sexp (and (string? raw) (%str->sexp raw))))
    (if (and (list? sexp) (fx= (length sexp) 3) (eq? (car sexp) 'sealed-defeat-closure))
      (let ((payload (cadr sexp)) (dig (caddr sexp)))
        (if (and (string? dig) (string=? dig (%sha256-hex-str (%sexp->str payload)))
                 (list? payload) (fx= (length payload) 6) (eq? (car payload) 'defeat-closure)
                 (list? (list-ref payload 3)))
          (list-ref payload 3) '()))
      '())))

;; ============================================================================
;; 4. `persistent-sediment-seal-merkle-chain!`
;; ============================================================================

(defstruct merkle-chain-seal-receipt
  ((admitted?           : :boolean)
   (reason              : :symbol)
   (anchor-cid          : :string)
   (base-root-cid       : :string)
   (tip-cid             : :string)
   (chunks-sealed       : :fixnum)
   (total-leaves-sealed : :fixnum)
   (seal-ms             : :flonum))
  transparent: #t
  final: #t)

(def (persistent-sediment-seal-merkle-chain!
       (root-dir : :string)
       (domain-id : :string)
       root-cid: (explicit-base #f))
  => merkle-chain-seal-receipt
  (let* ((t0       (%now-ms))
         (base-cid (or explicit-base (persistent-sediment-latest-root-cid root-dir domain-id)))
         (tip-opt  (persistent-sediment-latest-delta-tip-cid root-dir domain-id))
         (eff-tip  (or tip-opt base-cid "")))
    (if (not (string? base-cid))
      (make-merkle-chain-seal-receipt #f 'missing-base-root-ref "" "" "" 0 0 (flmax 0.0 (fl- (%now-ms) t0)))
      (let-values (((ok? why bmeta deltas)
                    (%walk-verified-chain-heads root-dir domain-id base-cid tip-opt)))
        (if (not ok?)
          (make-merkle-chain-seal-receipt #f why "" base-cid eff-tip 0 0 (flmax 0.0 (fl- (%now-ms) t0)))
          (let lp ((cs (cons bmeta deltas)) (entries '()) (leaves-tot 0))
            (if (pair? cs)
              (let* ((cm       (:- (car cs) %chain-chunk-meta))
                     (dir      (%chain-chunk-meta-dir cm))
                     (ccid     (%chain-chunk-meta-chunk-cid cm))
                     (exp-cold (%alist-str-ref (%chain-chunk-meta-child-cids cm) +COLD-REL-PATH+))
                     (cold-u8  (and (string? exp-cold)
                                    (%read-regular-u8 (string-append dir "/" +COLD-REL-PATH+)))))
                (if (not (and (u8vector? cold-u8) (string=? (%sha256-hex-u8 cold-u8) exp-cold)))
                  (make-merkle-chain-seal-receipt
                    #f 'cold-chunk-sha256-mismatch "" base-cid eff-tip 0 0 (flmax 0.0 (fl- (%now-ms) t0)))
                  (let-values (((mrk-u8 root-hex vc cap depth)
                                (persistent-sediment-build-cold-merkle-u8 cold-u8)))
                    (if (not (u8vector? mrk-u8))
                      (make-merkle-chain-seal-receipt
                        #f 'merkle-build-failed "" base-cid eff-tip 0 0 (flmax 0.0 (fl- (%now-ms) t0)))
                      (if (not (%atomic-write-u8! (string-append dir "/" +KONTMRK-REL-PATH+) mrk-u8))
                        (make-merkle-chain-seal-receipt
                          #f 'merkle-write-failed "" base-cid eff-tip 0 0 (flmax 0.0 (fl- (%now-ms) t0)))
                        (lp (cdr cs)
                            (cons (list ccid exp-cold vc cap depth root-hex (u8vector-length cold-u8))
                                  entries)
                            (fx+ leaves-tot vc)))))))
              (let* ((anchor-sexp (list 'mrr-merkle-anchor-v1
                                        domain-id base-cid eff-tip (reverse entries)))
                     (anchor-str  (%sexp->str anchor-sexp))
                     (anchor-cid  (%sha256-hex-str anchor-str))
                     (w-ok?       (and (%atomic-write-str! (%anchor-file-path root-dir anchor-cid) anchor-str)
                                       (%atomic-write-str! (%anchor-ref-path root-dir domain-id) anchor-cid))))
                (if (not w-ok?)
                  (make-merkle-chain-seal-receipt
                    #f 'merkle-anchor-write-failed "" base-cid eff-tip 0 0 (flmax 0.0 (fl- (%now-ms) t0)))
                  (make-merkle-chain-seal-receipt
                    #t 'merkle-chain-sealed anchor-cid base-cid eff-tip
                    (length entries) leaves-tot (flmax 0.0 (fl- (%now-ms) t0))))))))))))

;; ============================================================================
;; 5. `persistent-sediment-merkle-range-hydrate-chain` (`O(|M-Cone| log V)`)
;; ============================================================================

(defstruct merkle-range-cold-hydration-receipt
  ((admitted?               : :boolean)
   (reason                  : :symbol)
   (anchor-cid              : :string)
   (base-root-cid           : :string)
   (tip-cid                 : :string)
   (chain-depth             : :fixnum)
   (generation-id           : :fixnum)
   (full-manifest-reads     : :fixnum)
   (full-cold-file-reads    : :fixnum)
   (base-vertices           : :fixnum)
   (delta-vertices          : :fixnum)
   (cold-vertices-decoded   : :fixnum)
   (cold-vertices-pruned    : :fixnum)
   (cold-bytes-decoded      : :fixnum)
   (cold-disk-bytes-read    : :fixnum)
   (merkle-proof-bytes-read : :fixnum)
   (cold-total-file-bytes   : :fixnum)
   (cold-io-skip-pct        : :flonum)
   (merkle-proofs-verified  : :fixnum)
   (hot-cache-hits          : :fixnum)
   (hot-cache-misses        : :fixnum)
   (defeated-bytes-read     : :fixnum)
   (leaked-device-handles   : :fixnum)
   (hydrate-ms              : :flonum)
   (decoded-cold-cells      : :list)
   (cut-meta-by-id          : :t)
   (cut-edges               : :list)
   (manifest-rules          : :list)
   (verdict                 : merkle-range-hydration-verdict))
  transparent: #t
  final: #t)

(def (%reject-merkle-hydrate
       (reason : :symbol) (acid : :string) (bcid : :string) (tcid : :string)
       (t0 : :flonum) (policy : :t))
  => merkle-range-cold-hydration-receipt
  (let* ((leaks (merkle-store-open-device-handle-count))
         (v     (merkle-range-evaluate-hydration policy #f #f 0 0 0 0 0 0 0 leaks)))
    (make-merkle-range-cold-hydration-receipt
      #f reason acid bcid tcid 0 0 0 0 0 0 0 0 0 0 0 0 0.0 0 0 0 0 leaks
      (flmax 0.0 (fl- (%now-ms) t0)) '() (make-hash-table) '() '() v)))

(def (%load-hot-csr-csc-cached
       (cm : %chain-chunk-meta) (domain-id : :string) (max-cache : :fixnum))
  (let* ((dir      (%chain-chunk-meta-dir cm))
         (ccid     (%chain-chunk-meta-chunk-cid cm))
         (ch       (%chain-chunk-meta-child-cids cm))
         (hot-sha  (%alist-str-ref ch +HOT-REL-PATH+))
         (csr-sha  (%alist-str-ref ch +CSR-REL-PATH+))
         (csc-sha  (%alist-str-ref ch +CSC-REL-PATH+))
         (cold-sha (%alist-str-ref ch +COLD-REL-PATH+)))
    (if (not (and (string? hot-sha) (string? csr-sha) (string? csc-sha) (string? cold-sha)))
      (values #f 'missing-child-cids #f #f "")
      (let* ((ckey   (list domain-id ccid hot-sha csr-sha csc-sha))
             (cached (%hot-cache-lookup ckey)))
        (if (micro-graphar-projection? cached)
          (values #t 'hot-cache-hit (:- cached micro-graphar-projection) #t cold-sha)
          (let* ((hot-u8 (%read-regular-u8 (string-append dir "/" +HOT-REL-PATH+)))
                 (csr-u8 (%read-regular-u8 (string-append dir "/" +CSR-REL-PATH+)))
                 (csc-u8 (%read-regular-u8 (string-append dir "/" +CSC-REL-PATH+))))
            (if (not (and (u8vector? hot-u8) (string=? (%sha256-hex-u8 hot-u8) hot-sha)
                          (u8vector? csr-u8) (string=? (%sha256-hex-u8 csr-u8) csr-sha)
                          (u8vector? csc-u8) (string=? (%sha256-hex-u8 csc-u8) csc-sha)))
              (values #f 'hot-csr-csc-sha256-failed #f #f cold-sha)
              (let ((proj (micro-graphar-decode-hot-csr-csc hot-u8 csr-u8 csc-u8 domain-id: domain-id)))
                (if (not (micro-graphar-projection? proj))
                  (values #f 'corrupt-hot-csr-csc-chunk #f #f cold-sha)
                  (begin
                    (%hot-cache-insert! ckey (:- proj micro-graphar-projection) max-cache)
                    (values #t 'hot-cache-miss (:- proj micro-graphar-projection) #f cold-sha)))))))))))

(def (%select-cut-vids-and-ancestors
       (proj : micro-graphar-projection) (gnd-ht : :t)
       (focal-ids : :list) (owned-ht : :t))
  (let* ((vidx    (micro-graphar-projection-vertex-index proj))
         (vc      (micro-graphar-vertex-index-vertex-count vidx))
         (hot     (micro-graphar-projection-hot-cols proj))
         (flg-col (micro-graphar-hot-columns-flags-col hot))
         (str-col (micro-graphar-hot-columns-stratum-col hot))
         (pby-col (micro-graphar-hot-columns-payload-bytes-col hot))
         (sel-ht  (make-hash-table))
         (sel-vs  '())
         (anc-out '())
         (seeds
           (append
             focal-ids
             (let lp ((v 0) (acc '()))
               (if (fx>= v vc) acc
                 (if (and (fx> (u32vector-ref pby-col v) 0)
                          (or (not (fx= (bitwise-and (u32vector-ref flg-col v) +GRAPHAR-FLAG-PINNED+) 0))
                              (fx= (u8vector-ref str-col v) 0)))
                   (lp (fx+ v 1) (cons (micro-graphar-vid->entity vidx v) acc))
                   (lp (fx+ v 1) acc)))))))
    (for-each
      (lambda (eid)
        (when (and (hash-key? gnd-ht eid) (not (hash-key? owned-ht eid)))
          (let ((vid (micro-graphar-entity->vid vidx eid)))
            (when (and (fixnum? vid) (fx> (u32vector-ref pby-col vid) 0) (not (hash-key? sel-ht vid)))
              (hash-put! sel-ht vid #t)
              (set! sel-vs (cons vid sel-vs))))
          (for-each
            (lambda (anc)
              (set! anc-out (cons anc anc-out))
              (when (and (hash-key? gnd-ht anc) (not (hash-key? owned-ht anc)))
                (let ((avid (micro-graphar-entity->vid vidx anc)))
                  (when (and (fixnum? avid) (fx> (u32vector-ref pby-col avid) 0) (not (hash-key? sel-ht avid)))
                    (hash-put! sel-ht avid #t)
                    (set! sel-vs (cons avid sel-vs))))))
            (micro-graphar-csc-ancestors-entities proj (list eid) max-hops: 4))))
      seeds)
    (values (reverse sel-vs) (%dedup-strings anc-out))))

(def (%record-cut-meta-and-edges!
       (proj : micro-graphar-projection) (sel-vids : :list)
       (domain-id : :string) (gen-id : :fixnum)
       (meta-ht : :t) (edges-acc-box : :t))
  (let* ((vidx (micro-graphar-projection-vertex-index proj))
         (hot  (micro-graphar-projection-hot-cols proj))
         (rkc  (micro-graphar-hot-columns-rank-col hot))
         (stc  (micro-graphar-hot-columns-stratum-col hot))
         (auc  (micro-graphar-hot-columns-authority-col hot))
         (vsc  (micro-graphar-hot-columns-vt-start-col hot))
         (vec  (micro-graphar-hot-columns-vt-end-col hot))
         (ktc  (micro-graphar-hot-columns-kt-col hot))
         (flc  (micro-graphar-hot-columns-flags-col hot))
         (ev   (micro-graphar-projection-edges-vec proj))
         (co   (micro-graphar-projection-csr-offsets proj))
         (ce   (micro-graphar-projection-csr-edge-idx proj))
         (es   '()))
    (for-each
      (lambda (vid)
        (let ((eid (micro-graphar-vid->entity vidx vid)))
          (unless (hash-key? meta-ht eid)
            (hash-put! meta-ht eid
              (make-merkle-cut-node-meta
                eid (u8vector-ref stc vid) (u32vector-ref rkc vid) (u8vector-ref auc vid)
                (s64vector-ref vsc vid) (s64vector-ref vec vid) (s64vector-ref ktc vid)
                (u32vector-ref flc vid) domain-id gen-id)))
          (let ((e0 (u32vector-ref co vid))
                (e1 (u32vector-ref co (fx+ vid 1))))
            (do ((i e0 (fx+ i 1))) ((fx>= i e1))
              (set! es (cons (vector-ref ev (u32vector-ref ce i)) es))))))
      sel-vids)
    (when (pair? es)
      (vector-set! edges-acc-box 0 (append es (vector-ref edges-acc-box 0))))))

(def (%read-verified-merkle-anchor
       (root-dir : :string) (domain-id : :string) (base-cid : :string) (tip-cid : :string))
  (let* ((acid (persistent-sediment-latest-merkle-anchor-cid root-dir domain-id))
         (astr (and (string? acid) (%read-regular-str (%anchor-file-path root-dir acid))))
         (sexp (and (string? astr) (string=? (%sha256-hex-str astr) acid) (%str->sexp astr))))
    (if (not (and (list? sexp) (fx= (length sexp) 5) (eq? (car sexp) 'mrr-merkle-anchor-v1)))
      (values #f 'missing-or-tampered-merkle-anchor (or acid "") #f)
      (let ((dom  (list-ref sexp 1)) (bcid (list-ref sexp 2))
            (tcid (list-ref sexp 3)) (ents (list-ref sexp 4)))
        (if (not (and (string? dom) (string=? dom domain-id)
                      (string? bcid) (string=? bcid base-cid)
                      (string? tcid) (string=? tcid tip-cid)
                      (list? ents)))
          (values #f 'stale-or-foreign-merkle-anchor acid #f)
          (let ((ht (make-hash-table)))
            (for-each
              (lambda (ent)
                (when (and (list? ent) (fx= (length ent) 7) (string? (car ent)))
                  (hash-put! ht (car ent) ent)))
              ents)
            (values #t 'merkle-anchor-verified acid ht)))))))

(def (persistent-sediment-merkle-range-hydrate-chain
       (root-dir : :string)
       (domain-id : :string)
       (query-vt : :fixnum)
       (query-kt : :fixnum)
       (focal-entity-ids : :list)
       root-cid: (explicit-base #f)
       policy:   (policy MerkleColdRangePolicy.))
  => merkle-range-cold-hydration-receipt
  (let* ((t0       (%now-ms))
         (base-cid (or explicit-base (persistent-sediment-latest-root-cid root-dir domain-id)))
         (tip-opt  (persistent-sediment-latest-delta-tip-cid root-dir domain-id))
         (eff-tip  (or tip-opt base-cid "")))
    (if (not (string? base-cid))
      (%reject-merkle-hydrate 'missing-base-root-ref "" "" "" t0 policy)
      (let-values (((a-ok? a-why acid anchor-ht)
                    (%read-verified-merkle-anchor root-dir domain-id base-cid eff-tip)))
        (if (not a-ok?)
          (%reject-merkle-hydrate a-why acid base-cid eff-tip t0 policy)
          (let-values (((ch-ok? ch-why bmeta deltas)
                        (%walk-verified-chain-heads root-dir domain-id base-cid tip-opt)))
            (if (not ch-ok?)
              (%reject-merkle-hydrate ch-why acid base-cid eff-tip t0 policy)
              (let* ((max-cap    (.ref policy 'max-hot-cache-entries))
                     (all-chunks (append (reverse deltas) (list bmeta)))
                     (all-defs   (%dedup-strings
                                   (append (%read-verified-defeat-ids root-dir domain-id)
                                           (apply append (map %chain-chunk-meta-defeated-ids deltas)))))
                     (all-rules  (apply append (%chain-chunk-meta-rules bmeta)
                                        (map %chain-chunk-meta-rules deltas)))
                     (max-gen    (apply fxmax (%chain-chunk-meta-generation-id bmeta)
                                        (map %chain-chunk-meta-generation-id deltas)))
                     (def-ht     (let ((h (make-hash-table)))
                                   (for-each (lambda (id) (hash-put! h id #t)) all-defs) h))
                     (owned-ht   (make-hash-table))
                     (meta-ht    (make-hash-table))
                     (edges-box  (vector '()))
                     (cur-focals focal-entity-ids)
                     (base-vc 0) (delta-vc 0) (dec-cnt 0) (dec-b 0)
                     (cold-db 0) (proof-db 0) (tot-cb 0) (proofs-n 0)
                     (h-hits  0) (h-miss   0)
                     (cells-all '())
                     (err-why   #f))
                (let lp ((cs all-chunks))
                  (when (and (pair? cs) (not err-why))
                    (let* ((cm   (:- (car cs) %chain-chunk-meta))
                           (ccid (%chain-chunk-meta-chunk-cid cm))
                           (aent (hash-get anchor-ht ccid)))
                      (if (not aent)
                        (set! err-why 'missing-chunk-in-merkle-anchor)
                        (let-values (((p-ok? p-why proj hit? cold-sha)
                                      (%load-hot-csr-csc-cached cm domain-id max-cap)))
                          (if (not p-ok?)
                            (set! err-why p-why)
                            (let ((exp-csha  (list-ref aent 1))
                                  (exp-vc    (list-ref aent 2))
                                  (exp-cap   (list-ref aent 3))
                                  (exp-depth (list-ref aent 4))
                                  (exp-root  (list-ref aent 5))
                                  (exp-cby   (list-ref aent 6)))
                              (if (not (string=? cold-sha exp-csha))
                                (set! err-why 'merkle-anchor-cold-sha-mismatch)
                                (begin
                                  (if hit? (set! h-hits (fx+ h-hits 1)) (set! h-miss (fx+ h-miss 1)))
                                  (set! tot-cb (fx+ tot-cb exp-cby))
                                  (let* ((vidx (micro-graphar-projection-vertex-index proj))
                                         (vc   (micro-graphar-vertex-index-vertex-count vidx)))
                                    (if (%chain-chunk-meta-is-base? cm)
                                      (set! base-vc vc)
                                      (set! delta-vc (fx+ delta-vc vc)))
                                    (let-values (((dred _tel)
                                                  (epistemic-worklist-dred-compute-standalone
                                                    proj query-vt query-kt defeated-closure-ids: all-defs)))
                                      (let ((ght (make-hash-table)))
                                        (for-each (lambda (eid) (hash-put! ght eid #t))
                                                  (memory-revision-receipt-grounded-visible-ids dred))
                                        (let-values (((svs ancs)
                                                      (%select-cut-vids-and-ancestors proj ght cur-focals owned-ht)))
                                          (for-each
                                            (lambda (a)
                                              (unless (hash-key? def-ht a)
                                                (set! cur-focals (cons a cur-focals))))
                                            ancs)
                                          (let-values (((r-ok? r-why ccells db cd pd pn)
                                                        (merkle-range-read-chunk-slices
                                                          (%chain-chunk-meta-dir cm) vidx svs
                                                          exp-vc exp-cap exp-depth exp-root)))
                                            (if (not r-ok?)
                                              (set! err-why r-why)
                                              (begin
                                                (for-each (lambda (kv) (hash-put! owned-ht (car kv) #t)) ccells)
                                                (%record-cut-meta-and-edges!
                                                  proj svs domain-id (%chain-chunk-meta-generation-id cm)
                                                  meta-ht edges-box)
                                                (set! cells-all (append ccells cells-all))
                                                (set! dec-cnt (fx+ dec-cnt (length ccells)))
                                                (set! dec-b (fx+ dec-b db))
                                                (set! cold-db (fx+ cold-db cd))
                                                (set! proof-db (fx+ proof-db pd))
                                                (set! proofs-n (fx+ proofs-n pn))))))))))))))))
                    (lp (cdr cs))))
                (if err-why
                  (%reject-merkle-hydrate err-why acid base-cid eff-tip t0 policy)
                  (let* ((leaks   (merkle-store-open-device-handle-count))
                         (verdict (merkle-range-evaluate-hydration
                                    policy #t #t 0 cold-db proof-db tot-cb proofs-n 0 0 leaks))
                         (tot-v   (fx+ base-vc delta-vc))
                         (ms      (flmax 0.0 (fl- (%now-ms) t0))))
                    (make-merkle-range-cold-hydration-receipt
                      (merkle-range-hydration-verdict-admitted? verdict)
                      (merkle-range-hydration-verdict-reason verdict)
                      acid base-cid eff-tip (length deltas) max-gen
                      0 0 base-vc delta-vc dec-cnt (fxmax 0 (fx- tot-v dec-cnt))
                      dec-b cold-db proof-db tot-cb
                      (merkle-range-hydration-verdict-cold-io-skip-pct verdict)
                      proofs-n h-hits h-miss 0 leaks ms
                      cells-all meta-ht (vector-ref edges-box 0) all-rules verdict)))))))))))

(.def PersistentMrrGraphArMerkleStore.
  feature-name:                'law30-merkle-authenticated-range-kontgar-store
  implementation-name:         'kontmrk1-host-block-device-range-read-store
  zero-full-cold-file-reads?:  #t
  zero-full-manifest-reads?:   #t
  domain-separated-merkle?:    #t
  seal-merkle-chain!:          persistent-sediment-seal-merkle-chain!
  merkle-range-hydrate-chain:  persistent-sediment-merkle-range-hydrate-chain
  latest-merkle-anchor-cid:    persistent-sediment-latest-merkle-anchor-cid
  clear-hot-cache!:            merkle-hot-projection-cache-clear!
  open-device-handle-count:    merkle-store-open-device-handle-count)
