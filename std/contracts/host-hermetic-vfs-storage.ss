;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wait-Free CAS-COW In-Memory Hermetic VFS Storage Capability Helper
;;; (`std/contracts/host-hermetic-vfs-storage.ss`).
;;;
;;; Pure-Scheme lexical path & wait-free atomic-box VFS implementation for
;;; `HostStorageCap.`: ZERO physical filesystem, clock, or network primitives,
;;; ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .o .mix))

(export
  build-hermetic-host-storage-capability)

(declare (block) (standard-bindings) (extended-bindings))

(def (%settings->path spec) => :string
  (cond
    ((string? spec) (:- spec :string))
    ((pair? spec)
     (let lp ((xs spec))
       => :string
       (cond
         ((or (null? xs) (null? (cdr xs))) "")
         ((eq? (car xs) path:) (:- (cadr xs) :string))
         (else (lp (cddr xs))))))
    (else "")))

(def (%settings-binary? spec) => :boolean
  (and (pair? spec)
       (let lp ((xs spec))
         => :boolean
         (cond
           ((or (null? xs) (null? (cdr xs))) #f)
           ((and (eq? (car xs) char-encoding:)
                 (or (eq? (cadr xs) 'ISO-8859-1) (eq? (cadr xs) 'latin1)))
            #t)
           (else (lp (cddr xs)))))))

(def (%string-split-lines (s : :string)) => :list
  (let ((n (string-length s)))
    (let lp ((i 0 :- :fixnum) (st 0 :- :fixnum) (acc '() :- :list))
      => :list
      (cond
        ((fx>= i n)
         (let ((tail (if (fx< st n) (cons (substring s st n) acc) acc)))
           (:- (reverse tail) :list)))
        ((char=? (string-ref s i) #\newline)
         (lp (fx+ i 1) (fx+ i 1) (cons (substring s st i) acc)))
        (else (lp (fx+ i 1) st acc))))))

(def (%vfs-payload->string val) => :string
  (cond
    ((string? val) (:- val :string))
    ((u8vector? val) (:- (utf8->string val) :string))
    (else "")))

(def (%vfs-payload->u8vector val)
  (cond
    ((u8vector? val) val)
    ((string? val) (string->utf8 val))
    (else (u8vector))))

(def (%vfs-payload-size val) => :fixnum
  (cond
    ((u8vector? val) (u8vector-length val))
    ((string? val) (u8vector-length (string->utf8 val)))
    (else 0)))

(def (%string-prefix? (pfx : :string) (s : :string)) => :boolean
  (let ((pn (string-length pfx))
        (sn (string-length s)))
    (and (fx<= pn sn)
         (string=? pfx (substring s 0 pn)))))

(def (%string-has-char? (s : :string) (ch : :char)) => :boolean
  (let ((n (string-length s)))
    (let lp ((i 0 :- :fixnum))
      => :boolean
      (cond
        ((fx>= i n) #f)
        ((char=? (string-ref s i) ch) #t)
        (else (lp (fx+ i 1)))))))

(def (%alist-set xs (k : :string) v) => :list
  (let lp ((cur xs) (acc '() :- :list))
    => :list
    (cond
      ((null? cur) (:- (reverse (cons (cons k v) acc)) :list))
      ((string=? (caar cur) k)
       (:- (append (reverse acc) (cons (cons k v) (cdr cur))) :list))
      (else (lp (cdr cur) (cons (car cur) acc))))))

(def (%alist-del xs (k : :string)) => :list
  (let lp ((cur xs) (acc '() :- :list))
    => :list
    (cond
      ((null? cur) (:- (reverse acc) :list))
      ((string=? (caar cur) k) (:- (append (reverse acc) (cdr cur)) :list))
      (else (lp (cdr cur) (cons (car cur) acc))))))

(def (%alist-get xs (k : :string))
  (let lp ((cur xs))
    (cond
      ((null? cur) #f)
      ((string=? (caar cur) k) (car cur))
      (else (lp (cdr cur))))))

(def (%cas-update-box! abox fn)
  (let lp ()
    (let* ((old (atomic-box-ref abox (memory-order acquire)))
           (nxt (fn old)))
      (if (eq? (atomic-box-compare-and-swap! abox old nxt (memory-order acquire-release)) old)
        nxt
        (lp)))))

(def (%lexical-join-path (base : :string) (rel : :string)) => :string
  (let ((bn (string-length base)))
    (cond
      ((fx= bn 0) rel)
      ((char=? (string-ref base (fx- bn 1)) #\/) (string-append base rel))
      (else (string-append base "/" rel)))))

(def (%lexical-path-expand (p : :string) base (vcwd : :string) (vhome : :string)) => :string
  (let ((pn (string-length p)))
    (cond
      ((and (fx> pn 0) (char=? (string-ref p 0) #\/)) p)
      ((string=? p "~") vhome)
      ((and (fx>= pn 2) (char=? (string-ref p 0) #\~) (char=? (string-ref p 1) #\/))
       (%lexical-join-path vhome (substring p 2 pn)))
      ((and (string? base) (fx> (string-length (:- base :string)) 0))
       (%lexical-join-path (%lexical-path-expand (:- base :string) #f vcwd vhome) p))
      (else (%lexical-join-path vcwd p)))))

(def (%lexical-path-normalize (p : :string) (vcwd : :string) (vhome : :string)) => :string
  (let* ((abs (%lexical-path-expand p #f vcwd vhome))
         (n   (string-length abs)))
    (let lp ((i 0 :- :fixnum) (st 0 :- :fixnum) (stack '()))
      (if (fx> i n)
        (let ((segs (reverse stack)))
          (if (null? segs)
            "/"
            (let join ((xs segs) (acc ""))
              (if (null? xs) acc (join (cdr xs) (string-append acc "/" (:- (car xs) :string)))))))
        (let ((sep? (or (fx= i n) (char=? (string-ref abs i) #\/))))
          (if sep?
            (let ((seg (if (fx> i st) (substring abs st i) "")))
              (lp (fx+ i 1) (fx+ i 1)
                  (cond
                    ((or (fx= (string-length seg) 0) (string=? seg ".")) stack)
                    ((string=? seg "..") (if (pair? stack) (cdr stack) '()))
                    (else (cons seg stack)))))
            (lp (fx+ i 1) st stack)))))))

;; Wait-free CAS-COW in-memory VFS (ZERO physical disk access, atomic rename!).
(def (build-hermetic-host-storage-capability
       base-cap now-s-fn (initial-alist : :list)
       (virtual-cwd : :string) (virtual-home : :string))
  (let ((tbl-box    (make-atomic-box (:- initial-alist :list)))
        (dirs-box   (make-atomic-box '()))
        (mtimes-box (make-atomic-box '()))
        (locks-box  (make-atomic-box '())))
    (let* ((%lookup (lambda (p)
                      (let ((pair (%alist-get (:- (atomic-box-ref tbl-box (memory-order acquire)) :list) p)))
                        (and pair (cdr pair)))))
           (%mtime  (lambda (p)
                      (let ((pair (%alist-get (:- (atomic-box-ref mtimes-box (memory-order acquire)) :list) p)))
                        (if pair (cdr pair) (now-s-fn)))))
           (%open-in (lambda (spec)
                       (let* ((p (:- (%settings->path spec) :string))
                              (v (%lookup p)))
                         (unless v (error "hermetic-host-storage: file not found" p))
                         (if (or (u8vector? v) (%settings-binary? spec))
                           (open-input-u8vector (%vfs-payload->u8vector v))
                           (open-input-string (%vfs-payload->string v)))))))
      (.mix (.o provider-id: 'hermetic-host-storage
                registered?: #t
                vfs-box:     tbl-box
                vfs-dirs:    dirs-box
                call-with-input-file:
                  (lambda (spec proc)
                    (let ((p (%open-in spec)))
                      (try (proc p) (finally (close-port p)))))
                call-with-output-file:
                  (lambda (spec proc)
                    (let* ((path (%settings->path spec))
                           (bin? (%settings-binary? spec))
                           (port (if bin? (open-output-u8vector) (open-output-string))))
                      (let ((res (try (proc port) (finally (close-output-port port)))))
                        (let ((payload (if bin? (get-output-u8vector port) (get-output-string port))))
                          (%cas-update-box! tbl-box (lambda (xs) (%alist-set xs path payload))))
                        res)))
                open-input-file: %open-in
                open-output-file:
                  (lambda (spec)
                    (if (%settings-binary? spec) (open-output-u8vector) (open-output-string)))
                open-file: %open-in
                read-file-string:
                  (lambda (p)
                    (let ((v (%lookup p)))
                      (unless v (error "hermetic-host-storage: file not found" p))
                      (%vfs-payload->string v)))
                read-file-u8vector:
                  (lambda (p)
                    (let ((v (%lookup p)))
                      (unless v (error "hermetic-host-storage: file not found" p))
                      (%vfs-payload->u8vector v)))
                read-file-lines:
                  (lambda (p)
                    (let ((v (%lookup p)))
                      (unless v (error "hermetic-host-storage: file not found" p))
                      (%string-split-lines (%vfs-payload->string v))))
                write-file-u8vector:
                  (lambda (p u8v)
                    (%cas-update-box! tbl-box (lambda (xs) (%alist-set xs p u8v)))
                    (void))
                file-exists?:
                  (lambda (p _rest)
                    (or (and (%alist-get (:- (atomic-box-ref tbl-box (memory-order acquire)) :list) p) #t)
                        (and (%alist-get (:- (atomic-box-ref dirs-box (memory-order acquire)) :list) p) #t)))
                file-info:
                  (lambda (p _rest)
                    (let ((v (%lookup p)))
                      (cond
                        (v (vector 'hermetic-file-info 'regular (%vfs-payload-size v) (%mtime p)))
                        ((%alist-get (:- (atomic-box-ref dirs-box (memory-order acquire)) :list) p)
                         (vector 'hermetic-file-info 'directory 0 (%mtime p)))
                        (else (error "hermetic-host-storage: file not found" p)))))
                file-size:
                  (lambda (p)
                    (let ((v (%lookup p)))
                      (unless v (error "hermetic-host-storage: file not found" p))
                      (%vfs-payload-size v)))
                file-type:
                  (lambda (p)
                    (cond
                      ((%alist-get (:- (atomic-box-ref dirs-box (memory-order acquire)) :list) p) 'directory)
                      ((%alist-get (:- (atomic-box-ref tbl-box (memory-order acquire)) :list) p) 'regular)
                      (else (error "hermetic-host-storage: file not found" p))))
                delete-file:
                  (lambda (p)
                    (%cas-update-box! tbl-box (lambda (xs) (%alist-del xs p)))
                    (void))
                rename-file:
                  (lambda (oldp newp)
                    (let ((found? #f))
                      (%cas-update-box!
                        tbl-box
                        (lambda (xs)
                          (let ((pair (%alist-get xs oldp)))
                            (if (not pair)
                              (begin (set! found? #f) xs)
                              (begin
                                (set! found? #t)
                                (if (string=? oldp newp)
                                  xs
                                  (%alist-set (%alist-del xs oldp) newp (cdr pair))))))))
                      (unless found?
                        (error "hermetic-host-storage: rename source missing" oldp))
                      (void)))
                create-directory:
                  (lambda (spec)
                    (let ((d (%settings->path spec)))
                      (%cas-update-box! dirs-box (lambda (xs) (%alist-set xs d #t))))
                    (void))
                create-directory*:
                  (lambda (p)
                    (%cas-update-box! dirs-box (lambda (xs) (%alist-set xs p #t)))
                    (void))
                directory-files:
                  (lambda (spec)
                    (let* ((dir (%settings->path spec))
                           (pfx (if (and (fx> (string-length dir) 0)
                                         (char=? (string-ref dir (fx- (string-length dir) 1)) #\/))
                                  dir
                                  (string-append dir "/")))
                           (plen (string-length pfx))
                           (xs (:- (atomic-box-ref tbl-box (memory-order acquire)) :list)))
                      (let lp ((cur xs) (out '() :- :list))
                        => :list
                        (if (null? cur)
                          out
                          (let ((k (caar cur)))
                            (if (and (string? k) (%string-prefix? pfx k))
                              (let ((rel (substring k plen (string-length k))))
                                (if (and (fx> (string-length rel) 0)
                                         (not (%string-has-char? rel #\/)))
                                  (lp (cdr cur) (cons rel out))
                                  (lp (cdr cur) out)))
                              (lp (cdr cur) out)))))))
                copy-file:
                  (lambda (src dst)
                    (let ((v (%lookup src)))
                      (unless v (error "hermetic-host-storage: copy source missing" src))
                      (%cas-update-box! tbl-box (lambda (xs) (%alist-set xs dst v)))
                      (void)))
                set-mtime-s!:
                  (lambda (p mtime-s)
                    (let ((fl (if (flonum? mtime-s) mtime-s (exact->inexact mtime-s))))
                      (%cas-update-box! mtimes-box (lambda (xs) (%alist-set xs p fl))))
                    (void))
                try-acquire-lock!:
                  (lambda (lpath)
                    (if (or (not (string? lpath)) (fx= (string-length (:- lpath :string)) 0))
                      (values 'io-error #f)
                      (let lp ()
                        (let ((old (:- (atomic-box-ref locks-box (memory-order acquire)) :list)))
                          (if (%alist-get old lpath)
                            (values 'contended #f)
                            (let ((nxt (cons (cons lpath #t) old)))
                              (if (eq? (atomic-box-compare-and-swap!
                                         locks-box old nxt (memory-order acquire-release))
                                       old)
                                (values 'ok (cons 'hermetic-flock lpath))
                                (lp))))))))
                release-lock!:
                  (lambda (handle)
                    (when (and (pair? handle) (eq? (car handle) 'hermetic-flock) (string? (cdr handle)))
                      (let ((p (cdr handle)))
                        (%cas-update-box! locks-box (lambda (xs) (%alist-del xs p)))))
                    (void))
                path-expand:
                  (lambda (p base) (%lexical-path-expand (:- p :string) base virtual-cwd virtual-home))
                path-normalize:
                  (lambda (p) (%lexical-path-normalize (:- p :string) virtual-cwd virtual-home)))
            base-cap))))
