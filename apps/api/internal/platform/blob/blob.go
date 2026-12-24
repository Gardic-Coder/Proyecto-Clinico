package blob

import (
	"context"
	"fmt"
	"io"
	"strconv"
	"time"

	"github.com/minio/minio-go/v7"
	"github.com/minio/minio-go/v7/pkg/credentials"
)

// Store abstrae el almacenamiento de objetos S3 compatible (SeaweedFS en
// self-hosted / S3-compatible gestionado, #167) mediante minio-go/v7.
//
// Almacena dos clases de objetos claramente diferenciadas:
//   - Media transitoria (OCR/ASR/PWA): siempre con TTL corto (PutWithTTL).
//   - Blobs cifrados Zero-Knowledge de sincronización (#253).
type Store struct {
	client *minio.Client
	bucket string
}

func New(endpoint, accessKey, secretKey, bucket string, useSSL bool) (*Store, error) {
	client, err := minio.New(endpoint, &minio.Options{
		Creds:        credentials.NewStaticV4(accessKey, secretKey, ""),
		Secure:       useSSL,
		BucketLookup: minio.BucketLookupPath,
	})
	if err != nil {
		return nil, fmt.Errorf("s3: %w", err)
	}
	return &Store{client: client, bucket: bucket}, nil
}

// Ensure crea el bucket si no existe, reintentando mientras arranca el servicio S3.
func (s *Store) Ensure(ctx context.Context) error {
	var lastErr error
	for i := 0; i < 30; i++ {
		exists, err := s.client.BucketExists(ctx, s.bucket)
		if err == nil {
			if !exists {
				if err := s.client.MakeBucket(ctx, s.bucket, minio.MakeBucketOptions{}); err != nil {
					lastErr = err
				} else {
					return nil
				}
			} else {
				return nil
			}
		} else {
			lastErr = err
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-time.After(time.Second):
		}
	}
	return fmt.Errorf("s3 no disponible: %w", lastErr)
}

func (s *Store) Put(ctx context.Context, key string, r io.Reader, size int64, contentType string) error {
	_, err := s.client.PutObject(ctx, s.bucket, key, r, size, minio.PutObjectOptions{
		ContentType: contentType,
	})
	return err
}

// PutWithTTL almacena un objeto transitorio (p. ej. imagen/audio de OCR/ASR/PWA)
// etiquetándolo con su vencimiento UTC y TTL para purga automática (#167).
func (s *Store) PutWithTTL(ctx context.Context, key string, r io.Reader, size int64, contentType string, ttl time.Duration) error {
	if ttl <= 0 {
		ttl = time.Hour
	}
	expiresAt := time.Now().UTC().Add(ttl)
	_, err := s.client.PutObject(ctx, s.bucket, key, r, size, minio.PutObjectOptions{
		ContentType: contentType,
		UserMetadata: map[string]string{
			"mednexo-ttl-seconds": strconv.FormatInt(int64(ttl.Seconds()), 10),
			"mednexo-expires-at":  expiresAt.Format(time.RFC3339),
			"mednexo-ephemeral":   "true",
		},
	})
	return err
}

func (s *Store) Get(ctx context.Context, key string) (io.ReadCloser, error) {
	obj, err := s.client.GetObject(ctx, s.bucket, key, minio.GetObjectOptions{})
	if err != nil {
		return nil, err
	}
	if _, err := obj.Stat(); err != nil {
		_ = obj.Close()
		return nil, err
	}
	return obj, nil
}

func (s *Store) Delete(ctx context.Context, key string) error {
	return s.client.RemoveObject(ctx, s.bucket, key, minio.RemoveObjectOptions{})
}

func (s *Store) Healthy(ctx context.Context) error {
	_, err := s.client.BucketExists(ctx, s.bucket)
	return err
}
