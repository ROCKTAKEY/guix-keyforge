(use-modules (gnu) (guix gexp))
(use-package-modules gnupg cryptsetup linux ssh)

(operating-system
 (host-name "keyforge")
 (timezone "Etc/UTC")
 (kernel-arguments (cons* "ipv6.disable=1" "noresume" %default-kernel-arguments))
 (locale "en_US.utf8")
 (bootloader (bootloader-configuration
              (bootloader grub-bootloader)
              (targets '("/dev/sda"))
              (timeout 1)))
 ;; Guix replaces the root device and forces volatile-root? for iso9660.
 (file-systems (cons (file-system
                       (mount-point "/")
                       (device (file-system-label "GUIX_IMAGE"))
                       (type "iso9660"))
                     %base-file-systems))
 (swap-devices '())
 (packages (append (list gnupg pinentry-tty cryptsetup util-linux openssh)
                   %base-packages))
 (services
  (cons (simple-service 'keyforge etc-service-type
                        `(("keyforge/README.md" ,(local-file "README.md"))))
        %base-services)))
