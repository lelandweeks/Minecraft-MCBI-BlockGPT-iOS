module github.com/lelandweeks/Minecraft-MCBI-BlockGPT-iOS/engine

go 1.26.0

require (
	github.com/pion/dtls/v3 v3.1.16
	github.com/pion/logging v0.2.4
	github.com/pion/sctp v1.12.3
	github.com/pion/transport/v5 v5.1.7
)

require (
	github.com/pion/randutil v0.1.0 // indirect
	golang.org/x/crypto v0.52.0 // indirect
	golang.org/x/mobile v0.0.0-20261210021432-8278c22f72ca // indirect
	golang.org/x/mod v0.44.0 // indirect
	golang.org/x/sync v0.25.0 // indirect
	golang.org/x/sys v0.51.0 // indirect
	golang.org/x/tools v0.54.0 // indirect
)

tool (
	golang.org/x/mobile/cmd/gobind
	golang.org/x/mobile/cmd/gomobile
)
