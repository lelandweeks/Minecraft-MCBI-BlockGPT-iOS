// Vite gives the content of a file as text for an import that ends in "?raw".
declare module "*?raw" {
	const content: string;
	export default content;
}
