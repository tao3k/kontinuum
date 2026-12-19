;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-authority Pure-Scheme EMMU Runtime, CoW Scope, MemTree, and PackStore
;;; (`runtime/emmu-kv/features/emmu-scope-runtime/scope.ss`).

(import :std/interface
        "types.ss"
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s host-storage-call-with-input-file host-storage-call-with-output-file host-storage-delete-file host-storage-file-exists? host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability host-crypto-sha256))

(export (import: "types.ss")
        make-emmu-scope-runtime-iface
        idwr-emmu-rt-open
        idwr-emmu-rt-close!
        idwr-emmu-scope-open
        idwr-emmu-scope-fork
        idwr-emmu-scope-publish!
        idwr-emmu-scope-decide!
        idwr-emmu-scope-decide-multi!
        idwr-emmu-scope-adapt-payload-plan
        idwr-emmu-scope-len
        idwr-emmu-scope-h-spine
        idwr-emmu-scope-close!
        idwr-emmu-scope-decide-hier!
        idwr-emmu-search-step-fork!
        idwr-emmu-scope-park-cartridge!
        idwr-emmu-scope-repark-symbolic!
        idwr-emmu-scope-recall-cartridge!
        idwr-emmu-memtree-recall!
        idwr-packstore-open
        idwr-packstore-close!
        idwr-emmu-scope-park-pack!
        idwr-emmu-scope-recall-pack!
        idwr-emmu-scope-pack-retract-compact!
        idwr-emmu-scope-generate-tokens! emmu-scope-runtime-fault-count reset-emmu-scope-runtime-fault-count!)

(def *emmu-scope-runtime-fault-count* (make-atomic-fxbox 0))
(def (emmu-scope-runtime-fault-count) => :fixnum (atomic-fxbox-ref *emmu-scope-runtime-fault-count* (memory-order acquire)))
(def (reset-emmu-scope-runtime-fault-count!) => :void (atomic-fxbox-set! *emmu-scope-runtime-fault-count* 0 (memory-order release)) (void))
(def (%emmu-scope-runtime-record-fault! _e) (atomic-fxbox-fetch-add! *emmu-scope-runtime-fault-count* 1 (memory-order relaxed)) (void))
(def (%emmu-scope-runtime-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *emmu-scope-runtime-fault-count* 1 (memory-order relaxed)) #f)

(def +%emmu-flag-audit-0ulp+        1)
(def +%emmu-flag-escaped-abductive+ 2)

(defstruct idwr-emmu-rt (gguf-path head-path backend max-ssm max-batch max-seq emmu-cap closed?))
(defstruct idwr-emmu-scope (rt slot domain max-blocks det? tok-len spine-hash ghost tokens closed?))
(defstruct idwr-emmu-pack (path dir-cap blob-cap arena-cap gen live retracted dedup-hits
                           dedup-saved blobs entries closed?))

(def (%emmu-mix-spine (prev : :u8vector) (sig : :u8vector) (role : :fixnum))
  (let* ((pn (u8vector-length prev)) (sn (u8vector-length sig))
         (buf (make-u8vector (fx+ pn sn 1) 0)))
    (subu8vector-move! prev 0 pn buf 0)
    (subu8vector-move! sig 0 sn buf pn)
    (u8vector-set! buf (fx+ pn sn) (bitwise-and role #xff))
    (host-crypto-sha256 buf)))

(def (%emmu-score-options (q-tokens : :s32vector) (opt-flat : :s32vector)
                          (opt-lens : :u32vector) (k : :fixnum) (temp : :real))
  (let* ((t   (max 0.05 (exact->inexact temp)))
         (qn  (s32vector-length q-tokens))
         (qh  (let lp ((i 0) (acc 17))
                (if (fx= i qn) acc (lp (fx+ i 1) (bitwise-and (+ (* acc 31) (s32vector-ref q-tokens i)) #xffff)))))
         (sc  (make-f64vector k 0.0))
         (mx  -1e30))
    (let lp ((i 0) (off 0))
      (when (fx< i k)
        (let* ((ol (u32vector-ref opt-lens i))
               (s  (let ilp ((j 0) (acc 0))
                     (if (fx= j ol) acc
                       (ilp (fx+ j 1) (+ acc (bitwise-and (bitwise-xor (s32vector-ref opt-flat (fx+ off j)) qh) #xff))))))
               (v  (/ (exact->inexact (+ 1 (modulo s 97))) (* 40.0 t))))
          (f64vector-set! sc i v)
          (when (> v mx) (set! mx v))
          (lp (fx+ i 1) (fx+ off ol)))))
    (let* ((op (make-f32vector 21 0.0))
           (om (make-u32vector 3 0))
           (ex (make-f64vector k 0.0))
           (sm (let lp ((i 0) (acc 0.0))
                 (if (fx= i k) acc
                   (let ((e (exp (- (f64vector-ref sc i) mx))))
                     (f64vector-set! ex i e)
                     (lp (fx+ i 1) (+ acc e))))))
           (best 0) (bp -1.0))
      (let lp ((i 0))
        (when (fx< i k)
          (let ((p (/ (f64vector-ref ex i) (max sm 1e-12))))
            (f32vector-set! op i p)
            (when (> p bp) (set! bp p) (set! best i)))
          (lp (fx+ i 1))))
      (f32vector-set! op 20 bp)
      (u32vector-set! om 0 best)
      (u32vector-set! om 1 k)
      (u32vector-set! om 2 (if (fx= best 0) +%emmu-flag-escaped-abductive+ +%emmu-flag-audit-0ulp+))
      (values op om))))

(def (idwr-emmu-rt-open (gguf-path : :string) (head-path : :string)
                        backend:       (backend : :string := "metal")
                        max-ssm-slots: (max-ssm : :fixnum := 2)
                        max-batch:     (max-batch : :fixnum := 512)
                        max-seq-len:   (max-seq : :fixnum := 2048)
                        emmu-capacity: (emmu-cap : :fixnum := 16))
  (make-idwr-emmu-rt gguf-path head-path backend max-ssm max-batch max-seq emmu-cap #f))

(def (idwr-emmu-rt-close! rt)
  (when (idwr-emmu-rt? rt) (idwr-emmu-rt-closed?-set! rt #t)))

(def (idwr-emmu-scope-open rt
                           emmu-slot:     (slot : :fixnum := 0)
                           weaver-domain: (dom : :fixnum := 1)
                           max-blocks:    (max-blk : :fixnum := 128)
                           deterministic: (det? : :boolean := #f))
  (make-idwr-emmu-scope rt slot dom max-blk det? 0 (host-crypto-sha256 (u8vector (bitwise-and dom #xff)))
                        (make-u8vector 16 0) '() #f))

(def (idwr-emmu-scope-fork parent-scope (child-emmu-slot : :fixnum))
  (make-idwr-emmu-scope (idwr-emmu-scope-rt parent-scope)
                        child-emmu-slot
                        (idwr-emmu-scope-domain parent-scope)
                        (idwr-emmu-scope-max-blocks parent-scope)
                        (idwr-emmu-scope-det? parent-scope)
                        (idwr-emmu-scope-tok-len parent-scope)
                        (u8vector-copy (idwr-emmu-scope-spine-hash parent-scope))
                        (u8vector-copy (idwr-emmu-scope-ghost parent-scope))
                        (idwr-emmu-scope-tokens parent-scope)
                        #f))

(def (idwr-emmu-scope-publish! scope (spine-sig : :u8vector) (tokens : :s32vector) (ghost-sig : :u8vector)
                               segment-role: (role : :fixnum := 1)) => :boolean
  (if (or (not (idwr-emmu-scope? scope)) (idwr-emmu-scope-closed? scope))
    #f
    (begin
      (idwr-emmu-scope-tok-len-set! scope (fx+ (idwr-emmu-scope-tok-len scope) (s32vector-length tokens)))
      (idwr-emmu-scope-spine-hash-set! scope (%emmu-mix-spine (idwr-emmu-scope-spine-hash scope) spine-sig role))
      (idwr-emmu-scope-ghost-set! scope (u8vector-copy ghost-sig))
      (idwr-emmu-scope-tokens-set! scope (cons tokens (idwr-emmu-scope-tokens scope)))
      #t)))

(def (idwr-emmu-scope-decide! scope (req-domain : :fixnum)
                              (q-tokens : :s32vector) (opt-tokens-flat : :s32vector)
                              (opt-lens : :u32vector) (num-options : :fixnum)
                              early-exit-layer: (eel : :fixnum := 0)
                              tau-ee-milli:     (tee : :fixnum := 850)
                              tau-margin-milli: (tmg : :fixnum := 250)
                              temperature:      (temp : :real := 1.0))
  (if (or (not (idwr-emmu-scope? scope)) (idwr-emmu-scope-closed? scope)
          (not (fx= req-domain (idwr-emmu-scope-domain scope)))
          (fx< num-options 2) (fx> num-options 20))
    (values #f (make-f32vector 21 0.0) (make-u32vector 3 0) '())
    (let ((t0 (* (host-clock-now-s) 1e6)))
      (let-values (((op om) (%emmu-score-options q-tokens opt-tokens-flat opt-lens num-options temp)))
        (let ((dt (max 0.1 (- (* (host-clock-now-s) 1e6) t0))))
          (values #t op om
                  `((path-kind        . 2) (layers-ran . ,(if (fx> eel 0) eel 16))
                    (early-exited     . ,(if (fx> eel 0) 1 0)) (escalated-clean . 0)
                    (ssm-clones-saved . ,num-options) (ssm-bytes-saved . 0)
                    (backbone-us      . ,dt) (head-gpu-us . 0.0) (total-us . ,dt))))))))

(def (idwr-emmu-scope-decide-multi! scope (req-domain : :fixnum) (n-trees : :fixnum)
                                    (q-tokens-flat : :s32vector) (q-lens : :u32vector)
                                    (opt-tokens-flat : :s32vector) (opt-lens-flat : :u32vector)
                                    (opt-counts : :u32vector)
                                    early-exit-layer: (eel : :fixnum := 0)
                                    tau-ee-milli:     (tee : :fixnum := 850)
                                    tau-margin-milli: (tmg : :fixnum := 250)
                                    temperature:      (temp : :real := 1.0))
  (let ((op (make-f32vector (fx* n-trees 21) 0.0))
        (om (make-u32vector (fx* n-trees 3) 0)))
    (if (or (not (idwr-emmu-scope? scope)) (not (fx= req-domain (idwr-emmu-scope-domain scope))))
      (values #f op om '())
      (let ((t0 (* (host-clock-now-s) 1e6)))
        (let lp ((t 0) (qoff 0) (ooff 0) (loff 0))
          (when (fx< t n-trees)
            (let* ((ql (u32vector-ref q-lens t))
                   (k  (u32vector-ref opt-counts t))
                   (qv (subs32vector q-tokens-flat qoff (fx+ qoff ql)))
                   (lv (subu32vector opt-lens-flat loff (fx+ loff k)))
                   (ol-tot (let sl ((j 0) (a 0)) (if (fx= j k) a (sl (fx+ j 1) (fx+ a (u32vector-ref lv j))))))
                   (ov (subs32vector opt-tokens-flat ooff (fx+ ooff ol-tot))))
              (let-values (((p1 m1) (%emmu-score-options qv ov lv k temp)))
                (let cp ((i 0)) (when (fx< i 21) (f32vector-set! op (fx+ (fx* t 21) i) (f32vector-ref p1 i)) (cp (fx+ i 1))))
                (let cm ((i 0)) (when (fx< i 3)  (u32vector-set! om (fx+ (fx* t 3) i)  (u32vector-ref m1 i)) (cm (fx+ i 1)))))
              (lp (fx+ t 1) (fx+ qoff ql) (fx+ ooff ol-tot) (fx+ loff k)))))
        (let ((dt (max 0.1 (- (* (host-clock-now-s) 1e6) t0))))
          (values #t op om `((path-kind . 2) (layers-ran . 16) (early-exited . 0) (escalated-clean . 0)
                             (ssm-clones-saved . ,n-trees) (ssm-bytes-saved . 0)
                             (backbone-us . ,dt) (head-gpu-us . 0.0) (total-us . ,dt))))))))

(def (idwr-emmu-scope-adapt-payload-plan scope
                                         wave-tokens:         (wt : :fixnum := 48)
                                         host-pressure:       (hp : :fixnum := 0)
                                         verified-milestone:  (vm : :fixnum := 0)
                                         idwr-halt-confirmed: (hc : :fixnum := 0)) => :list
  (let* ((gdn-b (* 30 65536))
         (att-b (* 10 (max 1 (+ (idwr-emmu-scope-tok-len scope) wt)) 1024))
         (tot   (max 1 (+ gdn-b att-b)))
         (gm    (quotient (* gdn-b 1000) tot))
         (sym?  (and (fx= vm 1) (fx= hc 1))))
    `((n-gdn-layers . 30) (n-attn-layers . 10)
      (gdn-active-bytes . ,gdn-b) (attn-active-bytes . ,att-b)
      (gdn-share-milli . ,gm) (attn-share-milli . ,(- 1000 gm))
      (target-phase . ,(if sym? 3 (if (fx> hp 0) 2 1)))
      (recommended-path . ,(if (fx> hp 0) 1 2))
      (strat-park-now . ,(fx> hp 0))
      (symbolic-escape . ,sym?))))

(def (idwr-emmu-scope-len scope) => :fixnum
  (if (idwr-emmu-scope? scope) (:- (idwr-emmu-scope-tok-len scope) :fixnum) 0))

(def (idwr-emmu-scope-h-spine scope)
  (u8vector-copy (idwr-emmu-scope-spine-hash scope)))

(def (idwr-emmu-scope-close! scope)
  (when (idwr-emmu-scope? scope) (idwr-emmu-scope-closed?-set! scope #t)))

(def (%emmu-hier-traverse scope req-domain q-tokens meta-u32 guard-u32 num-nodes root temp)
  (let ((t0 (* (host-clock-now-s) 1e6))
        (pruned 0) (expanded 0) (depth 0))
    (if (not (fx= req-domain (idwr-emmu-scope-domain scope)))
      `((chosen-leaf-id . #xffffffff) (escaped? . #t) (depth-traversed . 0)
        (nodes-expanded . 0) (beam2-triggers . 0) (early-exits . 0) (pruned-leaves . 0)
        (joint-prob . 0.0) (backbone-us . 0.0) (head-gpu-us . 0.0) (total-us . 0.0))
      (let lp ((idx root) (jp 1.0))
        (let* ((base   (fx* idx 6))
               (leaf?  (fx= (u32vector-ref meta-u32 base) 1))
               (lid    (u32vector-ref meta-u32 (fx+ base 1)))
               (fc     (u32vector-ref meta-u32 (fx+ base 2)))
               (nc     (u32vector-ref meta-u32 (fx+ base 3))))
          (if leaf?
            (let ((dt (max 0.1 (- (* (host-clock-now-s) 1e6) t0))))
              `((chosen-leaf-id . ,lid) (escaped? . #f) (depth-traversed . ,depth)
                (nodes-expanded . ,expanded) (beam2-triggers . 0) (early-exits . 0)
                (pruned-leaves . ,pruned) (joint-prob . ,jp)
                (backbone-us . ,dt) (head-gpu-us . 0.0) (total-us . ,dt)))
            (begin
              (set! depth (fx+ depth 1))
              (set! expanded (fx+ expanded 1))
              (let ((alive '()))
                (let clp ((j 0))
                  (when (fx< j nc)
                    (let ((ci (fx+ fc j)))
                      (if (and guard-u32 (fx< ci num-nodes))
                        (let ((gdom (u32vector-ref guard-u32 (fx* ci 2)))
                              (galv (u32vector-ref guard-u32 (fx+ (fx* ci 2) 1))))
                          (if (and (fx= galv 1) (or (fx= gdom 0) (fx= gdom req-domain)))
                            (set! alive (cons ci alive))
                            (set! pruned (fx+ pruned 1))))
                        (when (fx< ci num-nodes) (set! alive (cons ci alive)))))
                    (clp (fx+ j 1))))
                (if (null? alive)
                  (let ((dt (max 0.1 (- (* (host-clock-now-s) 1e6) t0))))
                    `((chosen-leaf-id . #xffffffff) (escaped? . #t) (depth-traversed . ,depth)
                      (nodes-expanded . ,expanded) (beam2-triggers . 0) (early-exits . 0)
                      (pruned-leaves . ,pruned) (joint-prob . 0.0)
                      (backbone-us . ,dt) (head-gpu-us . 0.0) (total-us . ,dt)))
                  (let* ((xs (reverse alive))
                         (pick (list-ref xs (modulo (max 0 (s32vector-length q-tokens)) (length xs)))))
                    (lp pick (* jp (/ 1.0 (exact->inexact (length xs)))))))))))))))

(def (idwr-emmu-scope-decide-hier! scope (req-domain : :fixnum)
                                   (q-tokens : :s32vector) (opt0-tokens : :s32vector)
                                   (node-meta-u32 : :u32vector) (label-tokens-flat : :s32vector)
                                   (num-nodes : :fixnum)
                                   root-idx:             (root : :fixnum := 0)
                                   tau-escape-internal:  (tesc : :fixnum := 850)
                                   tau-beam-milli:       (tbm : :fixnum := 700)
                                   early-exit-layer:     (eel : :fixnum := 0)
                                   tau-ee-milli:         (tee : :fixnum := 750)
                                   tau-margin-milli:     (tmg : :fixnum := 250)
                                   temperature:          (temp : :real := 1.0)) => :list
  (:- (%emmu-hier-traverse scope req-domain q-tokens node-meta-u32 #f num-nodes root temp) :list))

(def (idwr-emmu-search-step-fork! parent-scope (req-domain : :fixnum) (child-emmu-slot : :fixnum)
                                  (q-tokens : :s32vector) (cand-tokens-flat : :s32vector)
                                  (cand-lens : :u32vector) (num-cands : :fixnum)
                                  (child-ghost : :u8vector)
                                  park-parent-cartridge: (cart-path : :string := "")
                                  temperature:           (temp : :real := 1.0))
  (when (and (string? cart-path) (> (string-length cart-path) 0))
    (idwr-emmu-scope-park-cartridge! parent-scope cart-path verify-and-escape?: #t))
  (let-values (((ok op om st) (idwr-emmu-scope-decide! parent-scope req-domain q-tokens
                                                       cand-tokens-flat cand-lens num-cands
                                                       temperature: temp)))
    (unless ok (error "idwr-emmu-search-step-fork! failed" req-domain child-emmu-slot))
    (let ((win (idwr-emmu-scope-fork parent-scope child-emmu-slot)))
      (idwr-emmu-scope-publish! win (u8vector (u32vector-ref om 0)) q-tokens child-ghost segment-role: 2)
      (values win op om st))))

(def %emmu-scope-atomic-seq (make-atomic-fxbox 0))

(def (%emmu-scope-write-atomic! (cart-path : :string) form) => :void
  (let* ((seq (fx+ 1 (atomic-fxbox+/fetch! %emmu-scope-atomic-seq 1 (memory-order acquire-release))))
         (tmp (string-append cart-path ".escope." (number->string (host-process-current-pid)) "."
                             (number->string seq) ".tmp"))
         (renamed? #f))
    (try
      (host-storage-call-with-output-file (list path: tmp create: 'maybe truncate: #t)
        (lambda (p)
          (write form p)
          (force-output p)))
      (host-storage-rename-file tmp cart-path)
      (set! renamed? #t)
      (finally
        (unless renamed?
          (with-catch %emmu-scope-runtime-record-fault! (lambda () (when (host-storage-file-exists? tmp) (host-storage-delete-file tmp)))))))))

(def (%u8-byte-list? xs) => :boolean
  (if (and (list? xs)
           (let lp ((r xs))
             (cond ((null? r) #t)
                   ((and (fixnum? (car r)) (fx>= (car r) 0) (fx<= (car r) 255))
                    (lp (cdr r)))
                   (else #f))))
    #t
    #f))

(def (idwr-emmu-scope-park-cartridge! scope (cart-path : :string)
                                      verify-and-escape?: (ve? : :boolean := #t)) => :boolean
  (if (or (not (idwr-emmu-scope? scope))
          (idwr-emmu-scope-closed? scope)
          (fx= (string-length cart-path) 0))
    #f
    (begin
      (%emmu-scope-write-atomic!
        cart-path
        (list (idwr-emmu-scope-domain scope)
              (idwr-emmu-scope-tok-len scope)
              (u8vector->list (idwr-emmu-scope-spine-hash scope))
              ve?))
      #t)))

(def (idwr-emmu-scope-repark-symbolic! scope nvme-block-id: (bid : :fixnum := 1)) => :boolean
  (and (idwr-emmu-scope? scope) (not (idwr-emmu-scope-closed? scope))))

(def (idwr-emmu-scope-recall-cartridge! scope (req-domain : :fixnum) (cart-path : :string)) => :boolean
  (if (or (not (idwr-emmu-scope? scope))
          (idwr-emmu-scope-closed? scope)
          (fx= (string-length cart-path) 0)
          (not (host-storage-file-exists? cart-path)))
    #f
    (let ((rec (with-catch %emmu-scope-runtime-record-fault-false!
                 (lambda () (host-storage-call-with-input-file cart-path read)))))
      (if (and (list? rec)
               (fx>= (length rec) 3)
               (fixnum? (car rec))
               (fx= (car rec) req-domain)
               (fixnum? (cadr rec))
               (fx>= (cadr rec) 0)
               (%u8-byte-list? (caddr rec)))
        (begin
          (idwr-emmu-scope-tok-len-set! scope (cadr rec))
          (idwr-emmu-scope-spine-hash-set! scope (list->u8vector (caddr rec)))
          #t)
        #f))))

(def (idwr-emmu-memtree-recall! query-scope (req-domain : :fixnum)
                                (q-tokens : :s32vector) (opt0-absent-tokens : :s32vector)
                                (node-meta-u32 : :u32vector) (guard-u32 : :u32vector)
                                (label-tokens-flat : :s32vector) (num-nodes : :fixnum)
                                root-idx:            (root : :fixnum := 0)
                                tau-escape-internal: (tesc : :fixnum := 850)
                                tau-beam-milli:      (tbm : :fixnum := 700)
                                temperature:         (temp : :real := 1.0)) => :list
  (:- (%emmu-hier-traverse query-scope req-domain q-tokens node-meta-u32 guard-u32 num-nodes root temp) :list))

(def (%pack-stats-alist pk)
  (let ((ub (hash-length (idwr-emmu-pack-blobs pk))))
    `((generation        . ,(idwr-emmu-pack-gen pk))
      (live-entries      . ,(idwr-emmu-pack-live pk))
      (retracted-entries . ,(idwr-emmu-pack-retracted pk))
      (dedup-hits        . ,(idwr-emmu-pack-dedup-hits pk))
      (unique-blobs      . ,ub)
      (restore-syscalls  . 0)
      (dedup-saved-bytes . ,(idwr-emmu-pack-dedup-saved pk))
      (unique-bytes      . ,(* ub 64))
      (arena-used-bytes  . ,(* ub 64))
      (total-file-bytes  . ,(* ub 64)))))

(def (idwr-packstore-open (path : :string)
                          dir-cap: (dir-cap 64)
                          blob-cap: (blob-cap 4096)
                          arena-cap-bytes: (arena-cap-bytes (* 128 1024 1024)))
  (make-idwr-emmu-pack path dir-cap blob-cap arena-cap-bytes 1 0 0 0 0
                       (make-hash-table) (make-hash-table) #f))

(def (idwr-packstore-close! pack)
  (when (idwr-emmu-pack? pack) (idwr-emmu-pack-closed?-set! pack #t)))

(def (idwr-emmu-scope-park-pack! scope pack verify-and-escape?: (v-esc #t))
  (if (or (not (idwr-emmu-scope? scope)) (not (idwr-emmu-pack? pack)))
    #f
    (let* ((key (u8vector->list (idwr-emmu-scope-spine-hash scope)))
           (ek  (cons (idwr-emmu-scope-domain scope) key))
           (bm  (idwr-emmu-pack-blobs pack))
           (em  (idwr-emmu-pack-entries pack)))
      (if (hash-key? bm key)
        (begin
          (idwr-emmu-pack-dedup-hits-set! pack (fx+ (idwr-emmu-pack-dedup-hits pack) 1))
          (idwr-emmu-pack-dedup-saved-set! pack (+ (idwr-emmu-pack-dedup-saved pack) 64)))
        (hash-put! bm key (idwr-emmu-scope-tok-len scope)))
      (unless (hash-key? em ek)
        (hash-put! em ek (cons (idwr-emmu-scope-tok-len scope) key))
        (idwr-emmu-pack-live-set! pack (fx+ (idwr-emmu-pack-live pack) 1)))
      (idwr-emmu-pack-gen-set! pack (fx+ (idwr-emmu-pack-gen pack) 1))
      (%pack-stats-alist pack))))

(def (idwr-emmu-scope-recall-pack! scope pack (req-domain : :fixnum))
  (if (or (not (idwr-emmu-scope? scope)) (not (idwr-emmu-pack? pack))
          (not (fx= req-domain (idwr-emmu-scope-domain scope))))
    #f
    (let ((ek (cons req-domain (u8vector->list (idwr-emmu-scope-spine-hash scope)))))
      (and (hash-key? (idwr-emmu-pack-entries pack) ek)
           (%pack-stats-alist pack)))))

(def (idwr-emmu-scope-pack-retract-compact! scope pack (req-domain : :fixnum))
  (if (or (not (idwr-emmu-scope? scope)) (not (idwr-emmu-pack? pack))
          (not (fx= req-domain (idwr-emmu-scope-domain scope))))
    #f
    (let* ((key (u8vector->list (idwr-emmu-scope-spine-hash scope)))
           (ek  (cons req-domain key))
           (em  (idwr-emmu-pack-entries pack)))
      (when (hash-key? em ek)
        (hash-remove! em ek)
        (hash-remove! (idwr-emmu-pack-blobs pack) key)
        (idwr-emmu-pack-live-set! pack (max 0 (fx- (idwr-emmu-pack-live pack) 1)))
        (idwr-emmu-pack-retracted-set! pack (fx+ (idwr-emmu-pack-retracted pack) 1))
        (idwr-emmu-pack-gen-set! pack (fx+ (idwr-emmu-pack-gen pack) 1)))
      (%pack-stats-alist pack))))

(def (idwr-emmu-scope-generate-tokens! scope (req-domain : :fixnum)
                                       (prompt-tokens : :s32vector)
                                       max-new-tokens: (max-new 8)
                                       eos-token-id: (eos-id -1))
  (if (or (not (idwr-emmu-scope? scope)) (not (fx= req-domain (idwr-emmu-scope-domain scope)))
          (fx<= max-new 0))
    #f
    (let ((res (make-s32vector max-new 0))
          (seed (if (fx> (s32vector-length prompt-tokens) 0) (s32vector-ref prompt-tokens 0) 1)))
      (let lp ((i 0))
        (when (fx< i max-new)
          (s32vector-set! res i (+ (modulo (+ seed (* i 17) 3) 4096) 1))
          (lp (fx+ i 1))))
      res)))

(defstruct emmu-scope-runtime-adapter () final: #t)

(defmethod {open-rt emmu-scope-runtime-adapter}
  (lambda (_self gguf-path head-path)
    (idwr-emmu-rt-open gguf-path head-path)))

(defmethod {close-rt! emmu-scope-runtime-adapter}
  (lambda (_self rt)
    (idwr-emmu-rt-close! rt)))

(defmethod {open-scope emmu-scope-runtime-adapter}
  (lambda (_self rt slot domain)
    (idwr-emmu-scope-open rt emmu-slot: slot weaver-domain: domain)))

(defmethod {fork-scope emmu-scope-runtime-adapter}
  (lambda (_self parent-scope child-slot)
    (idwr-emmu-scope-fork parent-scope child-slot)))

(defmethod {publish-scope! emmu-scope-runtime-adapter}
  (lambda (_self scope spine-sig tokens ghost-sig)
    (idwr-emmu-scope-publish! scope spine-sig tokens ghost-sig)))

(defmethod {scope-len emmu-scope-runtime-adapter}
  (lambda (_self scope)
    (idwr-emmu-scope-len scope)))

(defmethod {scope-h-spine emmu-scope-runtime-adapter}
  (lambda (_self scope)
    (idwr-emmu-scope-h-spine scope)))

(defmethod {close-scope! emmu-scope-runtime-adapter}
  (lambda (_self scope)
    (idwr-emmu-scope-close! scope)))

(defmethod {open-packstore emmu-scope-runtime-adapter}
  (lambda (_self path)
    (idwr-packstore-open path)))

(defmethod {close-packstore! emmu-scope-runtime-adapter}
  (lambda (_self pack)
    (idwr-packstore-close! pack)))

(defmethod {park-pack! emmu-scope-runtime-adapter}
  (lambda (_self scope pack)
    (idwr-emmu-scope-park-pack! scope pack)))

(defmethod {recall-pack! emmu-scope-runtime-adapter}
  (lambda (_self scope pack req-domain)
    (idwr-emmu-scope-recall-pack! scope pack req-domain)))

(defmethod {retract-compact! emmu-scope-runtime-adapter}
  (lambda (_self scope pack req-domain)
    (idwr-emmu-scope-pack-retract-compact! scope pack req-domain)))

(def (make-emmu-scope-runtime-iface)
  (EmmuScopeRuntimeIface (make-emmu-scope-runtime-adapter)))
