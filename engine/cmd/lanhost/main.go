// Command lanhost runs the engine of the MCBI app on a Mac, for testing.
package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"net"
	"os"
	"os/signal"
	"strconv"
	"syscall"

	"github.com/lelandweeks/Minecraft-MCBI-BlockGPT-iOS/engine/lanhost"
)

type printer struct{}

func (printer) OnStatus(report string) { fmt.Println("STATUS", report) }

func main() {
	mode := flag.String("mode", lanhost.ModeDirect, "how to announce the servers: direct or listen")
	iface := flag.String("iface", "", "Wi-Fi interface (default: the first en* interface with an IPv4 address)")
	debug := flag.Bool("v", false, "debug logging, including the ID of every Bedrock packet")
	transfer := flag.String("transfer", "", "test only: send the console to this host:port instead of the server or its forwarder")
	flag.Usage = func() {
		fmt.Fprintln(os.Stderr, "usage: lanhost [flags] host:port ...")
		flag.PrintDefaults()
	}
	flag.Parse()
	if err := run(*mode, *iface, *debug, *transfer, flag.Args()); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

func run(mode, iface string, debug bool, transfer string, addresses []string) error {
	if len(addresses) == 0 {
		return fmt.Errorf("no server given, for example play.example.com:19132")
	}
	engine, err := lanhost.NewEngine(mode, iface, lanhost.ForwarderURL, debug, printer{})
	if err != nil {
		return err
	}
	if transfer != "" {
		if err := engine.SetTestTransfer(transfer); err != nil {
			return err
		}
	}
	var servers []map[string]any
	for _, address := range addresses {
		host, portText, err := net.SplitHostPort(address)
		if err != nil {
			return err
		}
		port, err := strconv.Atoi(portText)
		if err != nil {
			return err
		}
		if result, err := engine.Check(host, port); err != nil {
			fmt.Fprintln(os.Stderr, address, "is not available:", err)
		} else if result.NotForwarded {
			fmt.Fprintln(os.Stderr, address, "answers, but the forwarder did not take it")
		}
		servers = append(servers, map[string]any{"id": address, "name": host, "host": host, "port": port})
	}
	list, err := json.Marshal(servers)
	if err != nil {
		return err
	}
	if err := engine.SetServers(string(list)); err != nil {
		return err
	}
	if err := engine.Start(); err != nil {
		return err
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	<-ctx.Done()
	engine.Stop()
	return nil
}
