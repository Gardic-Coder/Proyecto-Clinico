package migrations

import (
	"embed"
	"io/fs"
)

//go:embed core/*.sql
var coreRaw embed.FS

//go:embed server_ai/*.sql
var serverAIRaw embed.FS

// CoreFS contiene las migraciones del backend MVP (auth, cuenta y auditoría sin PII).
func CoreFS() fs.FS {
	sub, err := fs.Sub(coreRaw, "core")
	if err != nil {
		panic(err)
	}
	return sub
}

// ServerAIFS contiene las migraciones opcionales de IA en servidor (dormidas en MVP).
func ServerAIFS() fs.FS {
	sub, err := fs.Sub(serverAIRaw, "server_ai")
	if err != nil {
		panic(err)
	}
	return sub
}
