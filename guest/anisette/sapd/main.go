// SPDX-License-Identifier: GPL-3.0-or-later
//
// sapd answers the SAP ("Mescal") signing requests that iDroid's loopback AMS
// bridge sends to 127.0.0.1:8099/sign. The signing engine is ipatool's SAP
// package (github.com/majd/ipatool/v2, MIT, Copyright (c) 2021 Majd Ahmad),
// fetched by scripts/build-sapd.sh and compiled into this program; the Apple
// media assets it emulates are downloaded by the engine itself at first use and
// are never part of the repository.
package main

import (
	"context"
	"errors"
	"flag"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"sync"
	"syscall"
	"time"

	"github.com/majd/ipatool/v2/internal/sap"
)

const (
	sapSetupURL = "https://fpinit.itunes.apple.com/v1/signSapSetup/legacy"
	sapCertURL  = "https://s.mzstatic.com/sap/setupCert.plist"
	sapVersion  = uint32(200)
)

var sapHardwareID = []byte{0x02, 'H', 'K', 'I', 'O', 'S'}

// signerService creates the (slow, stateful) SAP signer once and reuses it.
type signerService struct {
	mu     sync.Mutex
	signer sap.ActionSigner
}

func (s *signerService) get() (sap.ActionSigner, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.signer != nil {
		return s.signer, nil
	}
	sg, err := sap.NewSigner(context.Background(), sap.Config{
		SetupURL:       sapSetupURL,
		CertificateURL: sapCertURL,
		Version:        sapVersion,
		HardwareID:     sapHardwareID,
	})
	if err != nil {
		return nil, err
	}
	s.signer = sg
	return sg, nil
}

func (s *signerService) close() {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.signer != nil {
		_ = s.signer.Close()
		s.signer = nil
	}
}

func main() {
	listen := flag.String("listen", "127.0.0.1:8099", "loopback address to listen on")
	home := flag.String("home", "", "HOME directory for the SAP asset cache (empty keeps the current HOME)")
	selftest := flag.Bool("selftest", false, "initialize the signer, sign one test buffer and exit")
	flag.Parse()

	if *home != "" {
		if err := os.MkdirAll(*home, 0o700); err != nil {
			log.Fatalf("sapd: create home: %v", err)
		}
		if err := os.Setenv("HOME", *home); err != nil {
			log.Fatalf("sapd: set HOME: %v", err)
		}
	}

	svc := &signerService{}
	defer svc.close()

	if *selftest {
		sg, err := svc.get()
		if err != nil {
			log.Fatalf("sapd: selftest init: %v", err)
		}
		sig, err := sg.Sign([]byte("idroid sapd selftest 0000000000000000"))
		if err != nil {
			log.Fatalf("sapd: selftest sign: %v", err)
		}
		log.Printf("sapd: SELFTEST OK signature=%d bytes", len(sig))
		return
	}

	mux := http.NewServeMux()
	mux.HandleFunc("/health", func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.WriteString(w, "ok\n")
	})
	mux.HandleFunc("/sign", func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "POST only", http.StatusMethodNotAllowed)
			return
		}
		body, err := io.ReadAll(io.LimitReader(r.Body, 4<<20))
		if err != nil || len(body) == 0 {
			http.Error(w, "empty or unreadable body", http.StatusBadRequest)
			return
		}
		sg, err := svc.get()
		if err != nil {
			log.Printf("sapd: signer unavailable: %v", err)
			http.Error(w, "signer unavailable: "+err.Error(), http.StatusServiceUnavailable)
			return
		}
		log.Printf("sapd: /sign %d bytes", len(body))
		sig, err := sg.Sign(body)
		if err != nil || len(sig) == 0 {
			log.Printf("sapd: sign failed for %d bytes: %v", len(body), err)
			http.Error(w, "sign failed", http.StatusInternalServerError)
			return
		}
		log.Printf("sapd: signed %d -> %d bytes", len(body), len(sig))
		w.Header().Set("Content-Type", "application/octet-stream")
		_, _ = w.Write(sig)
	})

	ln, err := net.Listen("tcp", *listen)
	if err != nil {
		log.Fatalf("sapd: listen %s: %v", *listen, err)
	}
	log.Printf("sapd: listening on %s", ln.Addr())

	// Warm the signer up so the first App Store request does not time out.
	go func() {
		start := time.Now()
		if _, err := svc.get(); err != nil {
			log.Printf("sapd: warmup failed after %s: %v", time.Since(start).Round(time.Second), err)
			return
		}
		log.Printf("sapd: signer ready after %s", time.Since(start).Round(time.Second))
	}()

	srv := &http.Server{Handler: mux, ReadHeaderTimeout: 15 * time.Second}
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()
	go func() {
		<-ctx.Done()
		shutdownCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_ = srv.Shutdown(shutdownCtx)
	}()

	if err := srv.Serve(ln); err != nil && !errors.Is(err, http.ErrServerClosed) {
		log.Fatalf("sapd: serve: %v", err)
	}
}
