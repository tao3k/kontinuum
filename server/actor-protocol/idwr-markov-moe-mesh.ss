;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 24: Gerbil-POO Semantic-Trajectory Markov Expert Prefetcher &
;;; Zero-Copy Metal 3 AMX Sparse MoE Actuator Mesh (`REQ-IDWR-21`, `< 240L`).
;;;   - Open-world `:clan/poo/object` prototypes (`MarkovExpertTrajectoryPredictor.`,
;;;     `ZeroCopyMetalMoeActuator.` inheriting `EpistemicEngine.`) — ZERO hardcoded
;;;     model names, ZERO 2-engine locks.
;;;   - Strict Single-Active-Big-MoE invariant (`active-big-models <= 1`) on 32 GB Mac.
;;;   - Integrates live `OpenJev-4B` semantic decision regimes (`EMMU-MemTree` episodes)
;;;     into a regime-conditioned Markov expert predictor that pre-warms the bounded
;;;     LFU-Aging L1 pool before real Metal 3 AMX GPU waves execute on `bytesNoCopy` slots.

(import (only-in :clan/poo/object .def .o .@ .call)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/actor-protocol/idwr-engine-mesh
        :tao3k/kontinuum/server/actor-protocol/idwr-sparse-pager)

(export
  idwr-metal-moe-markov-admitted?
  idwr-slab-fused-multilayer-admitted?
  MarkovExpertTrajectoryPredictor.
  make-markov-expert-predictor
  markov-predictor-observe-wave!
  markov-predictor-predict-layer
  markov-predictor-stats
  markov-predictor-save-journal!
  markov-predictor-load-journal!
  ZeroCopyMetalMoeActuator.
  make-zero-copy-metal-moe-actuator
  metal-moe-actuator-open!
  metal-moe-actuator-close!
  metal-moe-actuator-prewarm-regime!
  metal-moe-actuator-run-wave!
  metal-moe-actuator-run-fused-wave!
  metal-moe-actuator-eval-trajectory!
  idwr-full-depth-sliding-window-admitted?
  SlidingWindowMoeScheduler.
  make-sliding-window-moe-scheduler
  sliding-moe-open!
  sliding-moe-close!
  sliding-moe-run!)

(def (idwr-metal-moe-markov-admitted? active-big-models gpu-slot io-slot
                                      vpt-active vpt-staging
                                      slot-used-bytes slot-cap-bytes
                                      markov-hit-pct nan-inf-count)
  (= 1 (c-kont-idwr-metal-moe-admitted
         active-big-models gpu-slot io-slot vpt-active vpt-staging
         slot-used-bytes slot-cap-bytes markov-hit-pct nan-inf-count)))

(def (idwr-slab-fused-multilayer-admitted? active-big-models n-strata slab-stratum
                                           fused-layers cmd-buffers l1-memcpy-bytes
                                           slab-used slab-cap dom-match seal-ok)
  (= 1 (c-kont-idwr-slab-fused-admitted
         active-big-models n-strata slab-stratum fused-layers cmd-buffers
         l1-memcpy-bytes slab-used slab-cap dom-match seal-ok)))

;;; ----------------------------------------------------------------------------
;;; 1. Open-World Regime-Conditioned Markov Expert Trajectory Predictor (Plane 2)
;;; ----------------------------------------------------------------------------

(.def (MarkovExpertTrajectoryPredictor. self)
  decay:         0.85
  regime-tables: #f
  trans-tables:  #f
  obs-box:       #f
  pred-box:      #f)

(def (make-markov-expert-predictor (p-decay 0.85))
  (.o (:: @ MarkovExpertTrajectoryPredictor.)
    decay:         p-decay
    regime-tables: (make-hash-table)
    trans-tables:  (make-hash-table)
    obs-box:       (box 0)
    pred-box:      (box 0)))

(def (%bump-weighted-table! tbl decay expert-ids boost)
  (hash-for-each (lambda (k v) (hash-put! tbl k (* v decay))) tbl)
  (for-each (lambda (eid)
              (hash-put! tbl eid (+ (hash-ref tbl eid 0.0) boost)))
            expert-ids))

(def (markov-predictor-observe-wave! pred regime-sym layer-expert-lists
                                     (prev-regime-sym #f))
  (let ((rt (.@ pred regime-tables))
        (tt (.@ pred trans-tables))
        (dec (.@ pred decay)))
    (let loop ((ls layer-expert-lists) (layer 0))
      (when (pair? ls)
        (let* ((eids (car ls))
               (rkey (cons regime-sym layer))
               (rtbl (or (hash-ref rt rkey #f)
                         (let ((h (make-hash-table))) (hash-put! rt rkey h) h))))
          (%bump-weighted-table! rtbl dec eids 1.0)
          (when prev-regime-sym
            (let* ((tkey (list prev-regime-sym regime-sym layer))
                   (ttbl (or (hash-ref tt tkey #f)
                             (let ((h (make-hash-table))) (hash-put! tt tkey h) h))))
              (%bump-weighted-table! ttbl dec eids 1.5))))
        (loop (cdr ls) (+ layer 1))))
    (set-box! (.@ pred obs-box) (+ (unbox (.@ pred obs-box)) 1))))

(def (%insert-desc p sorted)
  (if (or (null? sorted) (> (cdr p) (cdar sorted)))
    (cons p sorted)
    (cons (car sorted) (%insert-desc p (cdr sorted)))))

(def (%sort-desc-pairs pairs)
  (let lp ((xs pairs) (acc '()))
    (if (null? xs) acc (lp (cdr xs) (%insert-desc (car xs) acc)))))

(def (markov-predictor-predict-layer pred regime-sym layer top-k
                                     (prev-regime-sym #f)
                                     (fallback-eids '(0 1 2 3 4 5 6 7)))
  (let ((rt (.@ pred regime-tables))
        (tt (.@ pred trans-tables))
        (scores (make-hash-table)))
    (let ((rtbl (hash-ref rt (cons regime-sym layer) #f)))
      (when rtbl
        (hash-for-each (lambda (k v) (hash-put! scores k (+ (hash-ref scores k 0.0) v)))
                       rtbl)))
    (when prev-regime-sym
      (let ((ttbl (hash-ref tt (list prev-regime-sym regime-sym layer) #f)))
        (when ttbl
          (hash-for-each (lambda (k v) (hash-put! scores k (+ (hash-ref scores k 0.0) (* 1.25 v))))
                         ttbl))))
    (set-box! (.@ pred pred-box) (+ (unbox (.@ pred pred-box)) 1))
    (if (= (hash-length scores) 0)
      (let take-fb ((xs fallback-eids) (n top-k) (acc '()))
        (if (or (<= n 0) (null? xs)) (reverse acc)
          (take-fb (cdr xs) (- n 1) (cons (car xs) acc))))
      (let* ((pairs (hash->list scores))
             (sorted (%sort-desc-pairs pairs)))
        (let take-k ((xs sorted) (n top-k) (acc '()))
          (if (or (<= n 0) (null? xs)) (reverse acc)
            (take-k (cdr xs) (- n 1) (cons (caar xs) acc))))))))

(def (markov-predictor-stats pred)
  `((observations       . ,(unbox (.@ pred obs-box)))
    (predictions        . ,(unbox (.@ pred pred-box)))
    (regime-entries     . ,(hash-length (.@ pred regime-tables)))
    (transition-entries . ,(hash-length (.@ pred trans-tables)))))

;;; ----------------------------------------------------------------------------
;;; 1b. Tenant-Isolated FNV-1a-Sealed Persistent Markov Trajectory Journal
;;; ----------------------------------------------------------------------------

(def (%fnv64-string str)
  (let* ((bs (string->bytes str))
         (n (u8vector-length bs))
         (mask (- (expt 2 64) 1)))
    (let lp ((i 0) (h 14695981039346656037))
      (if (= i n)
        h
        (lp (+ i 1)
            (bitwise-and (* (bitwise-xor h (u8vector-ref bs i)) 1099511628211) mask))))))

(def (%sexp->string obj)
  (let ((p (open-output-string)))
    (write obj p)
    (get-output-string p)))

(def (%table-of-tables->alist outer)
  (map (lambda (kv)
         (cons (car kv) (hash->list (cdr kv))))
       (hash->list outer)))

(def (markov-predictor-save-journal! pred domain-tag path)
  (let* ((payload `((version     . 1)
                    (domain      . ,domain-tag)
                    (decay       . ,(.@ pred decay))
                    (regimes     . ,(%table-of-tables->alist (.@ pred regime-tables)))
                    (transitions . ,(%table-of-tables->alist (.@ pred trans-tables)))))
         (seal (%fnv64-string (%sexp->string payload)))
         (doc `(markov-journal (seal . ,seal) (payload . ,payload)))
         (tmp (string-append path ".tmp")))
    (call-with-output-file tmp (lambda (p) (write doc p) (newline p)))
    (rename-file tmp path)
    `((seal . ,seal) (domain . ,domain-tag) (path . ,path))))

(def (markov-predictor-load-journal! pred expected-domain path)
  (if (not (file-exists? path))
    (values #f 'missing)
    (let ((doc (call-with-input-file path read)))
      (if (not (and (pair? doc) (eq? (car doc) 'markov-journal)))
        (values #f 'malformed)
        (let* ((seal-cell (assq 'seal (cdr doc)))
               (pay-cell  (assq 'payload (cdr doc))))
          (if (not (and seal-cell pay-cell))
            (values #f 'malformed)
            (let* ((seal (cdr seal-cell))
                   (payload (cdr pay-cell))
                   (recomp (%fnv64-string (%sexp->string payload)))
                   (dom-cell (assq 'domain payload)))
              (cond
               ((not (= seal recomp))
                (values #f 'seal-mismatch))
               ((not (and dom-cell (= (cdr dom-cell) expected-domain)))
                (values #f 'cross-tenant-rejected))
               (else
                (let ((rt (.@ pred regime-tables))
                      (tt (.@ pred trans-tables))
                      (regs (cdr (assq 'regimes payload)))
                      (trans (cdr (assq 'transitions payload))))
                  (for-each
                    (lambda (entry)
                      (let ((h (make-hash-table)))
                        (for-each (lambda (kv) (hash-put! h (car kv) (cdr kv))) (cdr entry))
                        (hash-put! rt (car entry) h)))
                    regs)
                  (for-each
                    (lambda (entry)
                      (let ((h (make-hash-table)))
                        (for-each (lambda (kv) (hash-put! h (car kv) (cdr kv))) (cdr entry))
                        (hash-put! tt (car entry) h)))
                    trans)
                  (values #t `((seal . ,seal)
                               (domain . ,expected-domain)
                               (regimes . ,(length regs))
                               (transitions . ,(length trans))))))))))))))

;;; ----------------------------------------------------------------------------
;;; 2. Zero-Copy Metal 3 AMX Sparse MoE Actuator (Plane 2 -> Plane 3 Bridge)
;;; ----------------------------------------------------------------------------

(.def (ZeroCopyMetalMoeActuator. self [EpistemicEngine.])
  engine-id:        'zero-copy-metal-moe
  role:             'metal-moe-actuator
  model-label:      "unnamed-moe"
  gguf-path:        #f
  kidx-path:        #f
  n-layers:         8
  l1-cap-mb:        256
  batch-tokens:     8
  top-k:            8
  pager-box:        #f
  exec-box:         #f
  active-big-box:   #f
  close!:           (lambda () (metal-moe-actuator-close! self)))

(def (make-zero-copy-metal-moe-actuator p-label p-gguf p-kidx
                                        (p-nl 8) (p-l1 256)
                                        (p-bt 8) (p-tk 8))
  (.o (:: @ ZeroCopyMetalMoeActuator.)
    engine-id:      (string->symbol (string-append "moe-" p-label))
    model-label:    p-label
    gguf-path:      p-gguf
    kidx-path:      p-kidx
    n-layers:       p-nl
    l1-cap-mb:      p-l1
    batch-tokens:   p-bt
    top-k:          p-tk
    pager-box:      (box #f)
    exec-box:       (box #f)
    active-big-box: (box 0)))

(def (metal-moe-actuator-open! act)
  (when (unbox (.@ act exec-box))
    (metal-moe-actuator-close! act))
  (let-values (((pg open-us kidx-hit?)
                (sparse-pager-open-cached (.@ act gguf-path)
                                          (.@ act kidx-path)
                                          hot-expert-cap-mb: (.@ act l1-cap-mb)
                                          ple-cap-mb: 0)))
    (let ((ex (c-kont-idwr-metal-moe-open pg
                                          (.@ act n-layers)
                                          (.@ act l1-cap-mb)
                                          (.@ act batch-tokens)
                                          (.@ act top-k))))
      (unless ex
        (c-kont-idwr-pager-close pg)
        (error "kont_idwr_metal_moe_exec_open failed" (.@ act model-label)))
      (set-box! (.@ act pager-box) pg)
      (set-box! (.@ act exec-box) ex)
      (set-box! (.@ act active-big-box) 1)
      `((open-us  . ,open-us)
        (kidx-hit . ,kidx-hit?)))))

(def (metal-moe-actuator-close! act)
  (let ((ex (unbox (.@ act exec-box)))
        (pg (unbox (.@ act pager-box))))
    (when ex
      (c-kont-idwr-metal-moe-close ex)
      (set-box! (.@ act exec-box) #f))
    (when pg
      (c-kont-idwr-pager-close pg)
      (set-box! (.@ act pager-box) #f))
    (set-box! (.@ act active-big-box) 0)))

(def (%list->u32vector xs)
  (let* ((n (length xs))
         (v (make-u32vector n 0)))
    (let loop ((rest xs) (i 0))
      (when (pair? rest)
        (u32vector-set! v i (car rest))
        (loop (cdr rest) (+ i 1))))
    v))

(def (%flatten-layer-lists layer-lists)
  (let ((flat '()))
    (for-each (lambda (ls) (for-each (lambda (e) (set! flat (cons e flat))) ls))
              layer-lists)
    (%list->u32vector (reverse flat))))

(def (metal-moe-actuator-prewarm-regime! act pred regime-sym
                                         (prev-regime-sym #f))
  (let ((ex (unbox (.@ act exec-box)))
        (nl (.@ act n-layers))
        (tk (.@ act top-k))
        (out2 (make-u32vector 2 0))
        (total-warmed 0)
        (used-mb 0))
    (let loop ((L 0))
      (when (< L nl)
        (let* ((eids (markov-predictor-predict-layer pred regime-sym L tk prev-regime-sym))
               (vec (%list->u32vector eids)))
          (when (= 1 (c-kont-idwr-metal-moe-prewarm-layer ex L vec (length eids) out2))
            (set! total-warmed (+ total-warmed (u32vector-ref out2 0)))
            (set! used-mb (u32vector-ref out2 1))))
        (loop (+ L 1))))
    `((warmed     . ,total-warmed)
      (l1-used-mb . ,used-mb))))

(def (metal-moe-actuator-run-wave! act layer-expert-lists
                                   (overlap? #t) (promote-l1? #t))
  (let* ((ex (unbox (.@ act exec-box)))
         (nl (length layer-expert-lists))
         (tk (length (car layer-expert-lists)))
         (flat (%flatten-layer-lists layer-expert-lists))
         (f6 (make-f64vector 6 0.0))
         (u10 (make-u64vector 10 0))
         (ok (c-kont-idwr-metal-moe-run-wave ex nl flat tk
                                             (if overlap? 1 0)
                                             (if promote-l1? 1 0)
                                             f6 u10)))
    (unless (= ok 1)
      (error "kont_idwr_metal_moe_exec_run_wave failed" (.@ act model-label)))
    `((wall-ms      . ,(f64vector-ref f6 0))
      (gpu-ms       . ,(f64vector-ref f6 1))
      (io-wait-ms   . ,(f64vector-ref f6 2))
      (y-l2-norm    . ,(f64vector-ref f6 3))
      (l1-hit-pct   . ,(f64vector-ref f6 4))
      (eff-gb-s     . ,(f64vector-ref f6 5))
      (layers-ran   . ,(u64vector-ref u10 0))
      (l1-hits      . ,(u64vector-ref u10 1))
      (l1-misses    . ,(u64vector-ref u10 2))
      (l1-used-mb   . ,(u64vector-ref u10 3))
      (l1-evictions . ,(u64vector-ref u10 4))
      (nan-inf      . ,(u64vector-ref u10 5))
      (req21-ok     . ,(= 1 (u64vector-ref u10 6)))
      (hidden-dim   . ,(u64vector-ref u10 7))
      (ffn-dim      . ,(u64vector-ref u10 8))
      (dtype-flags  . ,(u64vector-ref u10 9))
      (rss-mb       . ,(quotient (c-kont-idwr-phys-footprint-kb) 1024)))))

(def (metal-moe-actuator-run-fused-wave! act layer-expert-lists
                                         (promote-l1? #t)
                                         (journal-domain-match? #t)
                                         (journal-seal-ok? #t))
  (let* ((ex (unbox (.@ act exec-box)))
         (nl (length layer-expert-lists))
         (tk (length (car layer-expert-lists)))
         (flat (%flatten-layer-lists layer-expert-lists))
         (f6 (make-f64vector 6 0.0))
         (u12 (make-u64vector 12 0))
         (ok (c-kont-idwr-metal-moe-run-fused-wave
               ex nl flat tk
               (if promote-l1? 1 0)
               (if journal-domain-match? 1 0)
               (if journal-seal-ok? 1 0)
               f6 u12)))
    (unless (= ok 1)
      (error "kont_idwr_metal_moe_exec_run_fused_wave failed" (.@ act model-label)))
    `((wall-ms             . ,(f64vector-ref f6 0))
      (gpu-ms              . ,(f64vector-ref f6 1))
      (io-wait-ms          . ,(f64vector-ref f6 2))
      (y-l2-norm           . ,(f64vector-ref f6 3))
      (l1-hit-pct          . ,(f64vector-ref f6 4))
      (eff-gb-s            . ,(f64vector-ref f6 5))
      (layers-ran          . ,(u64vector-ref u12 0))
      (l1-hits             . ,(u64vector-ref u12 1))
      (l1-misses           . ,(u64vector-ref u12 2))
      (l1-used-mb          . ,(u64vector-ref u12 3))
      (l1-evictions        . ,(u64vector-ref u12 4))
      (nan-inf             . ,(u64vector-ref u12 5))
      (req22-ok            . ,(= 1 (u64vector-ref u12 6)))
      (cmd-buffers         . ,(u64vector-ref u12 7))
      (l1-hit-memcpy-bytes . ,(u64vector-ref u12 8))
      (slab-used-slots     . ,(u64vector-ref u12 9))
      (slab-cap-slots      . ,(u64vector-ref u12 10))
      (fused-layers        . ,(u64vector-ref u12 11))
      (rss-mb              . ,(quotient (c-kont-idwr-phys-footprint-kb) 1024)))))

(def (metal-moe-actuator-eval-trajectory! act pred steps)
  (let loop ((rest steps) (prev-reg #f) (acc '()))
    (if (null? rest)
      (reverse acc)
      (let* ((st (car rest))
             (reg (car st))
             (lists (cadr st))
             (pw (if prev-reg
                   (metal-moe-actuator-prewarm-regime! act pred reg prev-reg)
                   `((warmed . 0) (l1-used-mb . 0))))
             (wave (metal-moe-actuator-run-wave! act lists #t #t)))
        (markov-predictor-observe-wave! pred reg lists prev-reg)
        (loop (cdr rest) reg
              (cons `((regime . ,reg) (prewarm . ,pw) (wave . ,wave)) acc))))))

;;; ----------------------------------------------------------------------------
;;; 3. Full-Depth 30L/41L Double-Banked Sliding-Window Scheduler (Phase 26)
;;; ----------------------------------------------------------------------------

(def (idwr-full-depth-sliding-window-admitted? active-big total-layers win-layers
                                               gpu-bank io-bank win-slots half-cap
                                               total-cbs rss-mb budget-mb nan-inf)
  (= 1 (c-kont-idwr-sliding-win-admitted
         active-big total-layers win-layers gpu-bank io-bank
         win-slots half-cap total-cbs rss-mb budget-mb nan-inf)))

(.def (SlidingWindowMoeScheduler. self [EpistemicEngine.])
  engine-id:      'sliding-window-moe
  role:           'full-depth-moe-scheduler
  model-label:    "unnamed-full-moe"
  gguf-path:      #f
  kidx-path:      #f
  total-layers:   30
  slab-cap-mb:    288
  batch-tokens:   8
  top-k:          8
  pager-box:      #f
  sched-box:      #f
  close!:         (lambda () (sliding-moe-close! self)))

(def (make-sliding-window-moe-scheduler p-label p-gguf p-kidx p-total-layers p-slab-mb
                                        (p-bt 8) (p-tk 8))
  (.o (:: @ SlidingWindowMoeScheduler.)
    engine-id:    (string->symbol (string-append "slide-" p-label))
    model-label:  p-label
    gguf-path:    p-gguf
    kidx-path:    p-kidx
    total-layers: p-total-layers
    slab-cap-mb:  p-slab-mb
    batch-tokens: p-bt
    top-k:        p-tk
    pager-box:    (box #f)
    sched-box:    (box #f)))

(def (sliding-moe-open! sc)
  (when (unbox (.@ sc sched-box)) (sliding-moe-close! sc))
  (let-values (((pg open-us kidx-hit?)
                (sparse-pager-open-cached (.@ sc gguf-path)
                                          (.@ sc kidx-path)
                                          hot-expert-cap-mb: (.@ sc slab-cap-mb)
                                          ple-cap-mb: 0)))
    (let ((sm (c-kont-idwr-sliding-moe-open pg
                                            (.@ sc total-layers)
                                            (.@ sc slab-cap-mb)
                                            (.@ sc batch-tokens)
                                            (.@ sc top-k))))
      (unless sm
        (c-kont-idwr-pager-close pg)
        (error "kont_idwr_sliding_moe_open failed" (.@ sc model-label)))
      (set-box! (.@ sc pager-box) pg)
      (set-box! (.@ sc sched-box) sm)
      `((open-us . ,open-us) (kidx-hit . ,kidx-hit?)))))

(def (sliding-moe-close! sc)
  (let ((sm (unbox (.@ sc sched-box)))
        (pg (unbox (.@ sc pager-box))))
    (when sm (c-kont-idwr-sliding-moe-close sm) (set-box! (.@ sc sched-box) #f))
    (when pg (c-kont-idwr-pager-close pg) (set-box! (.@ sc pager-box) #f))))

(def (sliding-moe-run! sc layer-expert-lists win-layers (mode 'sliding))
  (let* ((sm (unbox (.@ sc sched-box)))
         (tk (length (car layer-expert-lists)))
         (flat (%flatten-layer-lists layer-expert-lists))
         (mode-i (if (eq? mode 'full-1cb) 1 0))
         (f6 (make-f64vector 6 0.0))
         (u10 (make-u64vector 10 0))
         (ok (c-kont-idwr-sliding-moe-run sm flat tk win-layers mode-i f6 u10)))
    (unless (= ok 1)
      (error "kont_idwr_sliding_moe_run failed" (.@ sc model-label) mode))
    `((wall-ms         . ,(f64vector-ref f6 0))
      (gpu-ms          . ,(f64vector-ref f6 1))
      (io-wait-ms      . ,(f64vector-ref f6 2))
      (y-l2-norm       . ,(f64vector-ref f6 3))
      (moe-tok-s       . ,(f64vector-ref f6 4))
      (eff-gb-s        . ,(f64vector-ref f6 5))
      (total-layers    . ,(u64vector-ref u10 0))
      (win-layers      . ,(u64vector-ref u10 1))
      (cmd-buffers     . ,(u64vector-ref u10 2))
      (half-slab-slots . ,(u64vector-ref u10 3))
      (win-slots       . ,(u64vector-ref u10 4))
      (nan-inf         . ,(u64vector-ref u10 5))
      (req23-ok        . ,(= 1 (u64vector-ref u10 6)))
      (rss-mb          . ,(u64vector-ref u10 7))
      (slab-mb         . ,(u64vector-ref u10 8))
      (total-bytes     . ,(u64vector-ref u10 9)))))
