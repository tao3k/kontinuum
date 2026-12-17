;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Engineering Rules & POO Policies `ND-13a` & `ND-13c`: Fail-Closed Signed
;;; Cross-Session Topic-Cluster Sediment Store (`HostStorageCap.`), Monotonic
;;; Temporal-Decay Evolution, Structured MRR-Data/DuckDB Tabular Record Export,
;;; and Zero-Eviction Markov Cold-Slice `MADV_WILLNEED` Pre-Advisor
;;; (`runtime/decode/topic-sediment-store.ss`).
;;;
;;; Strictly pure Gerbil Scheme + POO: ZERO C/FFI, ZERO new Metal kernels,
;;; ZERO raw mutexes, ZERO silent catches (atomic fault accounting + console log),
;;; `GLOBAL_SCC = 0`.

(import :std/sync/atomic
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-error-port)
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/expert-base-core-and-ascent-policy
        :tao3k/kontinuum/std/lease/topic-sediment-and-certificate-budget
        "device-program.ss"
        "pre-wired-transient-staging.ss"
        "pre-wired-expert-slab-driver.ss"
        "expert-lazy-loader.ss")

(export
  (struct-out topic-footprint-entry)
  topic-sediment-store-fault-count
  topic-sediment-make-layer-vecs
  topic-sediment-key
  topic-sediment-entry-decayed-peak
  topic-sediment-record-transition!
  topic-sediment-predict-next
  topic-sediment-encode-layer-topk
  topic-sediment-apply-decay-to-scores!
  topic-sediment-save!
  topic-sediment-load
  topic-sediment-record-valid?
  topic-sediment-export-records
  topic-sediment-prune-table!
  topic-sediment-save-table!
  topic-sediment-hydrate-table!
  topic-sediment-export-table
  topic-sediment-advise-cold-candidates!)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct topic-footprint-entry
  ((tenant-hash    : :integer)
   (slot-id        : :fixnum)
   (corpus-epoch   : :fixnum)
   (topic-hash     : :integer)
   (sig-hashes     : :list)
   (turns-recorded : :fixnum)
   (last-seen-turn : :fixnum)
   (layer-scores   : :vector)) ;; vector(L) of s32vector(E)
  transparent: #t
  final: #t)

(def (topic-sediment-make-layer-vecs (nl : :fixnum) (ne : :fixnum)) => :vector
  (let ((v (make-vector nl #f)))
    (do ((li 0 (fx+ li 1))) ((fx>= li nl) v)
      (vector-set! v li (make-s32vector ne 0)))))

(def (topic-sediment-key (ten-h : :integer) (slot-id : :fixnum) (epoch : :fixnum) (th : :integer)) => :string
  (string-append (number->string ten-h) "|" (number->string slot-id) "|"
                 (number->string epoch) "|" (number->string th)))

(def (topic-sediment-entry-decayed-peak
       (e : topic-footprint-entry) (age : :fixnum) (hl : :fixnum)
       (max-age : :fixnum) (nl : :fixnum) (ne : :fixnum)) => :fixnum
  (let ((dv (topic-footprint-entry-layer-scores e)) (peak 0))
    (do ((li 0 (fx+ li 1))) ((fx>= li nl) peak)
      (let ((sv (:- (vector-ref dv li) :s32vector)))
        (do ((ei 0 (fx+ ei 1))) ((fx>= ei ne))
          (let ((raw (s32vector-ref sv ei)))
            (when (fx> raw 0)
              (let ((d (nd13-decayed-score raw age hl max-age)))
                (when (fx> d peak) (set! peak d))))))))))

(def (topic-sediment-record-transition!
       trans-ht (src-key : :string) (dst-th : :integer) (max-trans : :fixnum)) => :void
  (let ((sub (or (hash-ref trans-ht src-key #f)
                 (if (fx< (hash-length trans-ht) max-trans)
                   (let ((nh (make-hash-table)))
                     (hash-put! trans-ht src-key nh)
                     nh)
                   #f))))
    (when sub
      (let ((cur (hash-ref sub dst-th 0)))
        (when (or (fx> cur 0) (fx< (hash-length sub) 8))
          (hash-put! sub dst-th (fxmin 65535 (fx+ cur 1)))))))
  (void))

(def (topic-sediment-predict-next trans-ht (src-key : :string))
  (let ((sub (hash-ref trans-ht src-key #f)))
    (if (not sub)
      (values 0 0)
      (let ((best-th 0) (best-c 0))
        (hash-for-each
          (lambda (dst-th cnt)
            (when (or (fx> cnt best-c) (and (fx= cnt best-c) (< dst-th best-th)))
              (set! best-c cnt)
              (set! best-th dst-th)))
          sub)
        (values best-th best-c)))))

(def +topic-sediment-store-faults+ (make-atomic-fxbox 0))

(def (topic-sediment-store-fault-count) => :fixnum
  (atomic-fxbox-ref +topic-sediment-store-faults+ (memory-order acquire)))

(def (%record-topic-sediment-fault! (label : :string) e) => :void
  (atomic-fxbox-fetch-add! +topic-sediment-store-faults+ 1 (memory-order acquire-release))
  (display (string-append "[topic-sediment-store] " label " fault: ") (host-console-error-port))
  (display-exception e (host-console-error-port))
  (void))

(def (%path-dirname (p : :string)) => :string
  (let ((n (string-length p)))
    (let lp ((i (fx- n 1)))
      (cond ((fx< i 0) ".")
            ((char=? (string-ref p i) #\/) (if (fx= i 0) "/" (substring p 0 i)))
            (else (lp (fx- i 1)))))))

;; Encode `vector(L)` of `s32vector(E)` scores into compact `L`-element list of
;; sorted `(eid . decayed-score)` pairs (`<= max-topk` per layer) after applying
;; deterministic temporal decay for `age-turns`.
(def (topic-sediment-encode-layer-topk
       (layer-scores : :vector)
       (n-layers : :fixnum)
       (n-experts : :fixnum)
       (age-turns : :fixnum)
       (half-life-turns : :fixnum)
       (max-age-turns : :fixnum)
       (max-topk : :fixnum)) => :list
  (let ((tmp (make-s32vector n-experts 0)))
    (let lp ((li 0) (acc '()))
      (if (fx>= li n-layers)
        (reverse acc)
        (let ((sv (:- (vector-ref layer-scores li) :s32vector)))
          (do ((ei 0 (fx+ ei 1))) ((fx>= ei n-experts))
            (let ((raw (s32vector-ref sv ei)))
              (s32vector-set! tmp ei
                (if (fx> raw 0)
                  (nd13-decayed-score raw age-turns half-life-turns max-age-turns)
                  0))))
          (lp (fx+ li 1) (cons (expert-extract-top-candidates tmp n-experts 1 max-topk) acc)))))))

;; Apply monotonic temporal decay in-place to `layer-scores` and return the peak
;; surviving score across all `(layer, expert)` entries (`0` if fully expired).
(def (topic-sediment-apply-decay-to-scores!
       (layer-scores : :vector)
       (n-layers : :fixnum)
       (n-experts : :fixnum)
       (age-turns : :fixnum)
       (half-life-turns : :fixnum)
       (max-age-turns : :fixnum)) => :fixnum
  (let ((peak 0))
    (do ((li 0 (fx+ li 1))) ((fx>= li n-layers) peak)
      (let ((sv (:- (vector-ref layer-scores li) :s32vector)))
        (do ((ei 0 (fx+ ei 1))) ((fx>= ei n-experts))
          (let ((raw (s32vector-ref sv ei)))
            (when (fx> raw 0)
              (let ((d (nd13-decayed-score raw age-turns half-life-turns max-age-turns)))
                (s32vector-set! sv ei d)
                (when (fx> d peak) (set! peak d))))))))))

;; Persist signed cross-session topic clusters + Markov transitions via `HostStorageCap.`.
;; `entries-payload`: list of `(topic-hash sig-hashes turns-recorded last-seen-turn layer-topk)`.
;; `transitions-payload`: list of `(prev-th curr-th count)`.
(def (topic-sediment-save!
       (path : :string)
       (model-digest : :integer)
       (n-layers : :fixnum)
       (n-experts : :fixnum)
       (tenant-hash : :integer)
       (slot-id : :fixnum)
       (corpus-epoch : :fixnum)
       (turn-clock : :fixnum)
       (entries-payload : :list)
       (transitions-payload : :list)) => :boolean
  (if (or (fx<= (string-length path) 0)
          (= model-digest 0)
          (fx<= n-layers 0)
          (fx<= n-experts 0)
          (fx< turn-clock 0))
    #f
    (with-catch
      (lambda (e) (%record-topic-sediment-fault! "save" e) #f)
      (lambda ()
        (let ((dir (%path-dirname path)))
          (when (and (fx> (string-length dir) 0) (not (string=? dir ".")))
            (host-storage-create-directory* dir)))
        (host-storage-call-with-output-file
          path
          (lambda (port)
            (write (list 'kont-nd13-topic-sediment
                         +nd13-topic-sediment-schema-ver+
                         model-digest n-layers n-experts
                         tenant-hash slot-id corpus-epoch
                         turn-clock
                         entries-payload
                         transitions-payload)
                   port)
            (newline port)))
        #t))))

;; Fail-closed load of signed cross-session topic sediment via `HostStorageCap.`.
;; Returns `(values ok? turn-clock entries-payload transitions-payload)`.
(def (topic-sediment-load
       (path : :string)
       (req-model-digest : :integer)
       (req-layers : :fixnum)
       (req-experts : :fixnum)
       (req-tenant-hash : :integer)
       (req-slot-id : :fixnum)
       (live-epoch : :fixnum))
  (if (or (fx<= (string-length path) 0) (not (host-storage-file-exists? path)))
    (values #f 0 '() '())
    (with-catch
      (lambda (e) (%record-topic-sediment-fault! "load" e) (values #f 0 '() '()))
      (lambda ()
        (let ((raw (host-storage-call-with-input-file path (lambda (p) (read p)))))
          (if (and (list? raw) (fx= (length raw) 11) (eq? (car raw) 'kont-nd13-topic-sediment))
            (let ((f-ver   (list-ref raw 1))
                  (f-mdig  (list-ref raw 2))
                  (f-nl    (list-ref raw 3))
                  (f-ne    (list-ref raw 4))
                  (f-ten   (list-ref raw 5))
                  (f-slot  (list-ref raw 6))
                  (f-ep    (list-ref raw 7))
                  (f-clk   (list-ref raw 8))
                  (f-ents  (list-ref raw 9))
                  (f-trans (list-ref raw 10)))
              (if (and (fixnum? f-ver) (integer? f-mdig) (fixnum? f-nl) (fixnum? f-ne)
                       (integer? f-ten) (fixnum? f-slot) (fixnum? f-ep)
                       (fixnum? f-clk) (fx>= (:- f-clk :fixnum) 0)
                       (list? f-ents) (list? f-trans)
                       (nd13-topic-sediment-load-admissible?
                         (:- f-ver :fixnum) f-mdig req-model-digest
                         (:- f-nl :fixnum) req-layers
                         (:- f-ne :fixnum) req-experts
                         f-ten req-tenant-hash
                         (:- f-slot :fixnum) req-slot-id
                         (:- f-ep :fixnum) live-epoch))
                (values #t (:- f-clk :fixnum) (:- f-ents :list) (:- f-trans :list))
                (values #f 0 '() '())))
            (values #f 0 '() '())))))))

;; Validate a structured MRR-Data / DuckDB tabular topic-sediment row alist.
(def (topic-sediment-record-valid? rec) => :boolean
  (and (list? rec)
       (let ((sv   (assq 'schema-ver rec))
             (mdig (assq 'model-digest rec))
             (ten  (assq 'tenant-hash rec))
             (sl   (assq 'slot-id rec))
             (ep   (assq 'corpus-epoch rec))
             (th   (assq 'topic-hash rec))
             (pk   (assq 'decayed-peak-score rec))
             (lt   (assq 'layer-topk rec)))
         (and (pair? sv) (fixnum? (cdr sv)) (fx= (:- (cdr sv) :fixnum) +nd13-topic-sediment-schema-ver+)
              (pair? mdig) (integer? (cdr mdig)) (not (= (cdr mdig) 0))
              (pair? ten) (integer? (cdr ten))
              (pair? sl) (fixnum? (cdr sl))
              (pair? ep) (fixnum? (cdr ep))
              (pair? th) (integer? (cdr th)) (not (= (cdr th) 0))
              (pair? pk) (fixnum? (cdr pk)) (fx>= (:- (cdr pk) :fixnum) 0)
              (pair? lt) (list? (cdr lt))))))

;; Build structured MRR-Data / DuckDB-ready tabular records from in-memory topic rows.
;; `raw-rows`: list of `(tenant-hash slot-id corpus-epoch topic-hash sig-hashes turns last-seen layer-scores)`.
(def (topic-sediment-export-records
       (model-digest : :integer)
       (n-layers : :fixnum)
       (n-experts : :fixnum)
       (turn-clock : :fixnum)
       (cfg : nd13-sediment-config)
       (raw-rows : :list)) => :list
  (let ((hl  (nd13-sediment-config-decay-half-life-turns cfg))
        (ma  (nd13-sediment-config-max-age-turns cfg))
        (mds (nd13-sediment-config-min-decayed-score cfg))
        (mtk (nd13-sediment-config-max-topk-per-layer cfg)))
    (let lp ((rs raw-rows) (acc '()))
      (if (null? rs)
        (reverse acc)
        (let* ((r    (:- (car rs) :list))
               (ten  (list-ref r 0))
               (sl   (:- (list-ref r 1) :fixnum))
               (ep   (:- (list-ref r 2) :fixnum))
               (th   (list-ref r 3))
               (sigs (:- (list-ref r 4) :list))
               (trns (:- (list-ref r 5) :fixnum))
               (lseen (:- (list-ref r 6) :fixnum))
               (lvec (:- (list-ref r 7) :vector))
               (age  (if (fx>= turn-clock lseen) (fx- turn-clock lseen) (fx+ ma 1)))
               (ltop (topic-sediment-encode-layer-topk lvec n-layers n-experts age hl ma mtk))
               (peak (let plp ((ls ltop) (p 0))
                       (if (null? ls) p
                         (let ((row (:- (car ls) :list)))
                           (plp (cdr ls)
                                (if (and (pair? row) (pair? (car row)))
                                  (fxmax p (:- (cdar row) :fixnum))
                                  p)))))))
          (if (nd13-topic-entry-expired? turn-clock lseen ma peak mds)
            (lp (cdr rs) acc)
            (lp (cdr rs)
                (cons `((schema-ver         . ,+nd13-topic-sediment-schema-ver+)
                        (model-digest       . ,model-digest)
                        (n-layers           . ,n-layers)
                        (n-experts          . ,n-experts)
                        (tenant-hash        . ,ten)
                        (slot-id            . ,sl)
                        (corpus-epoch       . ,ep)
                        (topic-hash         . ,th)
                        (sig-hashes         . ,sigs)
                        (turns-recorded     . ,trns)
                        (last-seen-turn     . ,lseen)
                        (age-turns          . ,age)
                        (decayed-peak-score . ,peak)
                        (layer-topk         . ,ltop))
                      acc))))))))

;; Prune expired entries and enforce `entry-count <= max-topic-entries` on `entries-ht`.
(def (topic-sediment-prune-table!
       entries-ht (turn-clock : :fixnum) (nl : :fixnum) (ne : :fixnum)
       (cfg : nd13-sediment-config)) => :fixnum
  (let ((ma  (nd13-sediment-config-max-age-turns cfg))
        (hl  (nd13-sediment-config-decay-half-life-turns cfg))
        (mds (nd13-sediment-config-min-decayed-score cfg))
        (mte (nd13-sediment-config-max-topic-entries cfg))
        (rem '())
        (evc 0))
    (hash-for-each
      (lambda (k ent)
        (let* ((e   (:- ent topic-footprint-entry))
               (ls  (topic-footprint-entry-last-seen-turn e))
               (age (if (fx>= turn-clock ls) (fx- turn-clock ls) (fx+ ma 1)))
               (pk  (topic-sediment-entry-decayed-peak e age hl ma nl ne)))
          (when (nd13-topic-entry-expired? turn-clock ls ma pk mds)
            (set! rem (cons k rem)))))
      entries-ht)
    (for-each (lambda (k) (hash-remove! entries-ht k) (set! evc (fx+ evc 1))) rem)
    (let lp ()
      (when (nd13-topic-registry-evict-needed? (hash-length entries-ht) mte)
        (let ((old-k #f) (old-t 1000000000))
          (hash-for-each
            (lambda (k ent)
              (let ((ls (topic-footprint-entry-last-seen-turn (:- ent topic-footprint-entry))))
                (when (or (not old-k) (fx< ls old-t))
                  (set! old-k k)
                  (set! old-t ls))))
            entries-ht)
          (when old-k
            (hash-remove! entries-ht old-k)
            (set! evc (fx+ evc 1))
            (lp)))))
    evc))

;; Collect decayed topic entries + transitions matching `(tenant, slot, epoch)` and save.
(def (topic-sediment-save-table!
       entries-ht trans-ht (path : :string) (mdig : :integer)
       (nl : :fixnum) (ne : :fixnum) (tenant-hash : :integer)
       (slot-id : :fixnum) (corpus-epoch : :fixnum) (turn-clock : :fixnum)
       (cfg : nd13-sediment-config)) => :boolean
  (let ((ma   (nd13-sediment-config-max-age-turns cfg))
        (hl   (nd13-sediment-config-decay-half-life-turns cfg))
        (mds  (nd13-sediment-config-min-decayed-score cfg))
        (mtk  (nd13-sediment-config-max-topk-per-layer cfg))
        (ents '())
        (trns '()))
    (hash-for-each
      (lambda (_k ent)
        (let ((e (:- ent topic-footprint-entry)))
          (when (and (= (topic-footprint-entry-tenant-hash e) tenant-hash)
                     (fx= (topic-footprint-entry-slot-id e) slot-id)
                     (fx= (topic-footprint-entry-corpus-epoch e) corpus-epoch))
            (let* ((ls  (topic-footprint-entry-last-seen-turn e))
                   (age (if (fx>= turn-clock ls) (fx- turn-clock ls) (fx+ ma 1)))
                   (pk  (topic-sediment-entry-decayed-peak e age hl ma nl ne)))
              (unless (nd13-topic-entry-expired? turn-clock ls ma pk mds)
                (let ((ltop (topic-sediment-encode-layer-topk
                              (topic-footprint-entry-layer-scores e) nl ne age hl ma mtk)))
                  (set! ents
                    (cons (list (topic-footprint-entry-topic-hash e)
                                (topic-footprint-entry-sig-hashes e)
                                (topic-footprint-entry-turns-recorded e)
                                ls ltop)
                          ents))))))))
      entries-ht)
    (let ((pfx (string-append (number->string tenant-hash) "|" (number->string slot-id) "|"
                              (number->string corpus-epoch) "|")))
      (hash-for-each
        (lambda (sk sub)
          (when (and (fx> (string-length sk) (string-length pfx))
                     (string=? (substring sk 0 (string-length pfx)) pfx))
            (let ((pth (string->number (substring sk (string-length pfx) (string-length sk)))))
              (when (integer? pth)
                (hash-for-each (lambda (dth cnt) (set! trns (cons (list pth dth cnt) trns))) sub)))))
        trans-ht))
    (topic-sediment-save! path mdig nl ne tenant-hash slot-id corpus-epoch turn-clock ents trns)))

;; Fail-closed hydrate signed topic clusters & Markov transitions into `entries-ht`/`trans-ht`.
;; Returns `(values ok? new-turn-clock hydrated-entries hydrated-transitions pruned-count)`.
(def (topic-sediment-hydrate-table!
       entries-ht trans-ht (path : :string) (mdig : :integer)
       (nl : :fixnum) (ne : :fixnum) (ten-h : :integer)
       (slot-id : :fixnum) (corpus-epoch : :fixnum) (cur-clock : :fixnum)
       (cfg : nd13-sediment-config))
  (let ((ma  (nd13-sediment-config-max-age-turns cfg))
        (hl  (nd13-sediment-config-decay-half-life-turns cfg))
        (mds (nd13-sediment-config-min-decayed-score cfg))
        (mtr (nd13-sediment-config-max-transitions cfg)))
    (let-values (((ok? f-clk ents trns)
                  (topic-sediment-load path mdig nl ne ten-h slot-id corpus-epoch)))
      (if (not ok?)
        (values #f cur-clock 0 0 0)
        (let ((clk (fxmax cur-clock f-clk)) (h-e 0) (h-t 0))
          (for-each
            (lambda (row)
              (when (and (list? row) (fx= (length row) 5))
                (let ((th (list-ref row 0)) (sigs (list-ref row 1))
                      (tcnt (list-ref row 2)) (ls (list-ref row 3)) (ltop (list-ref row 4)))
                  (when (and (integer? th) (not (= th 0)) (list? sigs)
                             (fixnum? tcnt) (fixnum? ls) (list? ltop))
                    (let* ((vecs (topic-sediment-make-layer-vecs nl ne))
                           (_    (expert-decode-layer-top-lists! vecs (:- ltop :list) nl ne))
                           (age  (if (fx>= clk (:- ls :fixnum)) (fx- clk (:- ls :fixnum)) (fx+ ma 1)))
                           (pk   (topic-sediment-apply-decay-to-scores! vecs nl ne age hl ma)))
                      (unless (nd13-topic-entry-expired? clk (:- ls :fixnum) ma pk mds)
                        (hash-put! entries-ht (topic-sediment-key ten-h slot-id corpus-epoch th)
                          (make-topic-footprint-entry
                            ten-h slot-id corpus-epoch th (:- sigs :list)
                            (fxmax 1 (:- tcnt :fixnum)) (:- ls :fixnum) vecs))
                        (set! h-e (fx+ h-e 1))))))))
            ents)
          (for-each
            (lambda (tr)
              (when (and (list? tr) (fx= (length tr) 3))
                (let ((pth (list-ref tr 0)) (dth (list-ref tr 1)) (cnt (list-ref tr 2)))
                  (when (and (integer? pth) (integer? dth) (not (= pth 0)) (not (= dth 0))
                             (not (= pth dth)) (fixnum? cnt) (fx> (:- cnt :fixnum) 0))
                    (let ((sk (topic-sediment-key ten-h slot-id corpus-epoch pth)))
                      (do ((i 0 (fx+ i 1))) ((fx>= i (fxmin 16 (:- cnt :fixnum))))
                        (topic-sediment-record-transition! trans-ht sk dth mtr))
                      (set! h-t (fx+ h-t 1)))))))
            trns)
          (let ((pr (topic-sediment-prune-table! entries-ht clk nl ne cfg)))
            (values #t clk h-e h-t pr)))))))

;; Export structured MRR-Data / DuckDB tabular rows directly from `entries-ht`.
(def (topic-sediment-export-table
       entries-ht (mdig : :integer) (nl : :fixnum) (ne : :fixnum)
       (turn-clock : :fixnum) (cfg : nd13-sediment-config)) => :list
  (let ((rows '()))
    (hash-for-each
      (lambda (_k ent)
        (let ((e (:- ent topic-footprint-entry)))
          (set! rows
            (cons (list (topic-footprint-entry-tenant-hash e)
                        (topic-footprint-entry-slot-id e)
                        (topic-footprint-entry-corpus-epoch e)
                        (topic-footprint-entry-topic-hash e)
                        (topic-footprint-entry-sig-hashes e)
                        (topic-footprint-entry-turns-recorded e)
                        (topic-footprint-entry-last-seen-turn e)
                        (topic-footprint-entry-layer-scores e))
                  rows))))
      entries-ht)
    (topic-sediment-export-records mdig nl ne turn-clock cfg rows)))

;; `ND-13c`: Zero-eviction, OS-page-cache-only `MADV_WILLNEED` advisory for cold
;; non-resident predicted next-topic experts (`<= 2 * L * max-per-layer` slices!).
;; Leaves EVERY Tier-1 slot (Base-Core + Dynamic) completely untouched!
(def (topic-sediment-advise-cold-candidates!
       (drv : pre-wired-expert-slab-driver)
       (n-layers : :fixnum)
       (n-experts : :fixnum)
       (layer-scores : :vector)
       (max-per-layer : :fixnum)) => :fixnum
  (if (or (fx<= max-per-layer 0) (fx<= n-layers 0) (fx<= n-experts 0))
    0
    (let* ((prog (pre-wired-expert-slab-driver-prog drv))
           (pool (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
           (stg  (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
           (lays (pre-wired-expert-slab-driver-layers drv))
           (gs   (pre-wired-transient-staging-gu-stride stg))
           (ds   (pre-wired-transient-staging-dn-stride stg))
           (cap-slices (fx* 2 (fx* n-layers max-per-layer)))
           (advised 0))
      (do ((li 0 (fx+ li 1))) ((or (fx>= li n-layers) (fx>= advised cap-slices)) advised)
        (let* ((lay   (:- (vector-ref lays li) pre-wired-slab-layer))
               (e2s   (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector))
               (sv    (:- (vector-ref layer-scores li) :s32vector))
               (cands (expert-extract-top-candidates sv n-experts 1 (fx* 2 max-per-layer)))
               (issued 0))
          (let lp ((xs cands))
            (when (and (pair? xs) (fx< issued max-per-layer) (fx<= (fx+ advised 2) cap-slices))
              (let ((eid (:- (caar xs) :fixnum)))
                ;; Only advise COLD non-resident experts (`e2s[eid] < 0`); 0 Tier-1 evictions!
                (when (and (fx>= eid 0) (fx< eid n-experts) (fx< (s32vector-ref e2s eid) 0))
                  (let ((gu-off (nd11-slice-byte-off (pre-wired-slab-layer-gu-base-off lay) eid gs))
                        (dn-off (nd11-slice-byte-off (pre-wired-slab-layer-dn-base-off lay) eid ds)))
                    (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-gu-path lay) gu-off gs)
                    (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-dn-path lay) dn-off ds)
                    (set! issued (fx+ issued 1))
                    (set! advised (fx+ advised 2))
                    (set! (pre-wired-transient-staging-hc-affinity-advises stg)
                      (fx+ (pre-wired-transient-staging-hc-affinity-advises stg) 1)))))
              (lp (cdr xs)))))))))
