package aiclient

import "io"

// File describe un archivo que se enviará en streaming al servicio de IA.
// Size debe ser el tamaño exacto del contenido disponible en Reader.
type File struct {
	Name        string
	ContentType string
	Size        int64
	Reader      io.Reader
}
