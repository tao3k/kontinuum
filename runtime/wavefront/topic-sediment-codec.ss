;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Signed Cross-Session Topic-Sediment Persistence Codec, Temporal Decay,
;;; Tabular Record Validator & Fault Telemetry
;;; (`runtime/wavefront/topic-sediment-codec.ss`).

(import :std/sync/atomic
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-error-port)
        :tao3k/kontinuum/std/lease/topic-sediment-and-certificate-budget
        :tao3k/kontinuum/std/lease/stream-cert-and-memory-rectification
        "expert-overlay-loader.ss")

(export
  +topic-sediment-store-faults+
  topic-sediment-store-fault-count
  %record-topic-sediment-fault!
  %path-dirname
  topic-sediment-encode-layer-topk
  topic-sediment-apply-decay-to-scores!
  topic-sediment-save!
  %topic-sediment-load-ex
  topic-sediment-load
  topic-sediment-record-valid?)

(declare (block) (standard-bindings) (extended-bindings))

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
       (transitions-payload : :list)
       rect-meta: (rect-meta #f)) => :boolean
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
            (write (if rect-meta
                     (list 'kont-nd13-topic-sediment
                           +sediment-schema-ver-v2+
                           model-digest n-layers n-experts
                           tenant-hash slot-id corpus-epoch
                           turn-clock
                           entries-payload
                           transitions-payload
                           rect-meta)
                     (list 'kont-nd13-topic-sediment
                           +nd13-topic-sediment-schema-ver+
                           model-digest n-layers n-experts
                           tenant-hash slot-id corpus-epoch
                           turn-clock
                           entries-payload
                           transitions-payload))
                   port)
            (newline port)))
        #t))))

;; Fail-closed load of signed cross-session topic sediment (v1 & v2) via `HostStorageCap.`.
;; Returns `(values ok? turn-clock entries-payload transitions-payload rect-meta-opt)`.
(def (%topic-sediment-load-ex
       (path : :string)
       (req-model-digest : :integer)
       (req-layers : :fixnum)
       (req-experts : :fixnum)
       (req-tenant-hash : :integer)
       (req-slot-id : :fixnum)
       (live-epoch : :fixnum))
  (if (or (fx<= (string-length path) 0) (not (host-storage-file-exists? path)))
    (values #f 0 '() '() #f)
    (with-catch
      (lambda (e) (%record-topic-sediment-fault! "load" e) (values #f 0 '() '() #f))
      (lambda ()
        (let ((raw (host-storage-call-with-input-file path (lambda (p) (read p)))))
          (if (and (list? raw)
                   (or (fx= (length raw) 11) (fx= (length raw) 12))
                   (eq? (car raw) 'kont-nd13-topic-sediment))
            (let ((f-ver   (list-ref raw 1))
                  (f-mdig  (list-ref raw 2))
                  (f-nl    (list-ref raw 3))
                  (f-ne    (list-ref raw 4))
                  (f-ten   (list-ref raw 5))
                  (f-slot  (list-ref raw 6))
                  (f-ep    (list-ref raw 7))
                  (f-clk   (list-ref raw 8))
                  (f-ents  (list-ref raw 9))
                  (f-trans (list-ref raw 10))
                  (f-rmeta (and (fx= (length raw) 12) (list-ref raw 11))))
              (if (and (fixnum? f-ver) (integer? f-mdig) (fixnum? f-nl) (fixnum? f-ne)
                       (integer? f-ten) (fixnum? f-slot) (fixnum? f-ep)
                       (fixnum? f-clk) (fx>= (:- f-clk :fixnum) 0)
                       (list? f-ents) (list? f-trans)
                       (or (fx= (:- f-ver :fixnum) +sediment-schema-ver-v1+)
                           (fx= (:- f-ver :fixnum) +sediment-schema-ver-v2+))
                       (nd13-topic-sediment-load-admissible?
                         +nd13-topic-sediment-schema-ver+ f-mdig req-model-digest
                         (:- f-nl :fixnum) req-layers
                         (:- f-ne :fixnum) req-experts
                         f-ten req-tenant-hash
                         (:- f-slot :fixnum) req-slot-id
                         (:- f-ep :fixnum) live-epoch))
                (values #t (:- f-clk :fixnum) (:- f-ents :list) (:- f-trans :list) f-rmeta)
                (values #f 0 '() '() #f)))
            (values #f 0 '() '() #f)))))))

(def (topic-sediment-load
       (path : :string)
       (req-model-digest : :integer)
       (req-layers : :fixnum)
       (req-experts : :fixnum)
       (req-tenant-hash : :integer)
       (req-slot-id : :fixnum)
       (live-epoch : :fixnum))
  (let-values (((ok? clk ents trns _rm)
                (%topic-sediment-load-ex path req-model-digest req-layers req-experts
                                         req-tenant-hash req-slot-id live-epoch)))
    (values ok? clk ents trns)))

;; Validate a structured MRR-Data / DuckDB tabular topic-sediment row alist (v1 & v2).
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
         (and (pair? sv) (fixnum? (cdr sv))
              (or (fx= (:- (cdr sv) :fixnum) +sediment-schema-ver-v1+)
                  (fx= (:- (cdr sv) :fixnum) +sediment-schema-ver-v2+))
              (pair? mdig) (integer? (cdr mdig)) (not (= (cdr mdig) 0))
              (pair? ten) (integer? (cdr ten))
              (pair? sl) (fixnum? (cdr sl))
              (pair? ep) (fixnum? (cdr ep))
              (pair? th) (integer? (cdr th)) (not (= (cdr th) 0))
              (pair? pk) (fixnum? (cdr pk)) (fx>= (:- (cdr pk) :fixnum) 0)
              (pair? lt) (list? (cdr lt))))))
