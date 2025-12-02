// manifest-converter converts Kueue manifests from namespace-scoped to cluster-scoped resources.
// It converts Role to ClusterRole and RoleBinding to ClusterRoleBinding.
package main

import (
	"fmt"
	"io"
	"os"

	"gopkg.in/yaml.v3"
)

func main() {
	if len(os.Args) != 3 {
		fmt.Fprintf(os.Stderr, "Usage: %s <input.yaml> <output.yaml>\n", os.Args[0])
		os.Exit(1)
	}

	inputPath := os.Args[1]
	outputPath := os.Args[2]

	input, err := os.Open(inputPath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "Error opening input file: %v\n", err)
		os.Exit(1)
	}
	defer input.Close()

	output, err := os.Create(outputPath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "Error creating output file: %v\n", err)
		os.Exit(1)
	}
	defer output.Close()

	decoder := yaml.NewDecoder(input)
	encoder := yaml.NewEncoder(output)
	encoder.SetIndent(2)
	defer encoder.Close()

	converted := 0
	for {
		var doc map[string]interface{}
		if err := decoder.Decode(&doc); err != nil {
			if err == io.EOF {
				break
			}
			// Skip invalid documents
			fmt.Fprintf(os.Stderr, "Warning: skipping invalid document: %v\n", err)
			continue
		}
		if doc == nil {
			continue
		}

		kind, _ := doc["kind"].(string)
		metadata, _ := doc["metadata"].(map[string]interface{})
		if metadata == nil {
			metadata = make(map[string]interface{})
		}

		// Convert Role to ClusterRole
		if kind == "Role" {
			originalName := metadata["name"].(string)
			doc["kind"] = "ClusterRole"
			delete(metadata, "namespace")
			metadata["name"] = originalName + "-cluster"
			fmt.Printf("Converted Role '%s' to ClusterRole '%s-cluster'\n", originalName, originalName)
			converted++
		}

		// Convert RoleBinding to ClusterRoleBinding
		if kind == "RoleBinding" {
			originalName := metadata["name"].(string)
			doc["kind"] = "ClusterRoleBinding"
			delete(metadata, "namespace")
			metadata["name"] = originalName + "-cluster"

			// Update roleRef if it references a Role
			if roleRef, ok := doc["roleRef"].(map[string]interface{}); ok {
				if roleRef["kind"] == "Role" {
					roleRefName := roleRef["name"].(string)
					roleRef["kind"] = "ClusterRole"
					roleRef["name"] = roleRefName + "-cluster"
				}
			}

			fmt.Printf("Converted RoleBinding '%s' to ClusterRoleBinding '%s-cluster'\n", originalName, originalName)
			converted++
		}

		if err := encoder.Encode(doc); err != nil {
			fmt.Fprintf(os.Stderr, "Error encoding document: %v\n", err)
			os.Exit(1)
		}
	}

	fmt.Printf("Conversion complete: %d resources converted\n", converted)
}
