"""Rich console output utilities."""

from typing import Optional
from rich.console import Console as RichConsole
from rich.progress import (
    Progress,
    SpinnerColumn,
    TextColumn,
    BarColumn,
    TaskProgressColumn,
    TimeRemainingColumn,
    DownloadColumn,
)
from rich.panel import Panel
from rich.table import Table
from rich import box


class Console:
    """Wrapper for Rich console with styled output."""

    def __init__(self):
        self.console = RichConsole()
        self._step_count = 0
        self._total_steps = 9

    def set_total_steps(self, total: int) -> None:
        """Set total number of steps."""
        self._total_steps = total

    def banner(self, title: str, subtitle: Optional[str] = None) -> None:
        """Display application banner."""
        content = f"[bold]{title}[/bold]"
        if subtitle:
            content += f"\n[dim]{subtitle}[/dim]"

        self.console.print(
            Panel(
                content,
                box=box.DOUBLE,
                border_style="cyan",
                padding=(1, 2),
            )
        )

    def step(self, title: str) -> None:
        """Display a step header."""
        self._step_count += 1
        self.console.print()
        self.console.rule(
            f"[bold blue][STEP {self._step_count}/{self._total_steps}][/bold blue] "
            f"[bold]{title}[/bold]",
            style="blue",
        )

    def info(self, message: str) -> None:
        """Display info message."""
        self.console.print(f"  [cyan]→[/cyan] {message}")

    def detail(self, message: str) -> None:
        """Display detail message (dimmed)."""
        self.console.print(f"    [dim]{message}[/dim]")

    def success(self, message: str) -> None:
        """Display success message."""
        self.console.print(f"  [green]✓[/green] {message}")

    def warning(self, message: str) -> None:
        """Display warning message."""
        self.console.print(f"  [yellow]⚠[/yellow] {message}")

    def error(self, message: str) -> None:
        """Display error message."""
        self.console.print(f"  [red]✗[/red] {message}")

    def wait(self, message: str) -> None:
        """Display waiting message."""
        self.console.print(f"  [magenta]⋯[/magenta] {message}")

    def step_complete(self, duration: Optional[str] = None) -> None:
        """Mark step as complete."""
        msg = "[green]━━━ Step Complete[/green]"
        if duration:
            msg += f" [dim]({duration})[/dim]"
        self.console.print(msg)

    def build_summary(
        self,
        build_id: str,
        ova_file: str,
        image_name: str,
        region: str,
        tenancy: str,
    ) -> None:
        """Display build summary."""
        self.console.print()
        self.console.print(f"    [dim]Build ID:      {build_id}[/dim]")
        self.console.print(f"    [dim]OVA File:      {ova_file}[/dim]")
        self.console.print(f"    [dim]Image Name:    {image_name}[/dim]")
        self.console.print(f"    [dim]Region:        {region}[/dim]")
        self.console.print(f"    [dim]Tenancy:       {tenancy[:40]}...[/dim]")
        self.console.print()

    def config_table(self, items: dict, title: str = "Configuration") -> None:
        """Display configuration as table."""
        table = Table(title=title, box=box.SIMPLE)
        table.add_column("Setting", style="cyan")
        table.add_column("Value", style="white")

        for key, value in items.items():
            table.add_row(key, str(value))

        self.console.print(table)

    def progress_bar(self) -> Progress:
        """Create a progress bar context."""
        return Progress(
            SpinnerColumn(),
            TextColumn("[progress.description]{task.description}"),
            BarColumn(),
            TaskProgressColumn(),
            TimeRemainingColumn(),
            console=self.console,
        )

    def download_progress(self) -> Progress:
        """Create a download progress bar."""
        return Progress(
            SpinnerColumn(),
            TextColumn("[progress.description]{task.description}"),
            BarColumn(),
            DownloadColumn(),
            TaskProgressColumn(),
            TimeRemainingColumn(),
            console=self.console,
        )

    def final_summary(
        self,
        success: bool,
        image_id: Optional[str] = None,
        image_name: Optional[str] = None,
        duration: Optional[str] = None,
        error: Optional[str] = None,
    ) -> None:
        """Display final build summary."""
        self.console.print()

        if success:
            content = "[bold green]Build Complete![/bold green]\n\n"
            content += f"Image Name: [cyan]{image_name}[/cyan]\n"
            content += f"Image OCID: [dim]{image_id}[/dim]\n"
            if duration:
                content += f"Duration: [dim]{duration}[/dim]"

            self.console.print(
                Panel(content, title="Success", border_style="green", box=box.DOUBLE)
            )
        else:
            content = "[bold red]Build Failed[/bold red]\n\n"
            if error:
                content += f"Error: {error}"

            self.console.print(
                Panel(content, title="Error", border_style="red", box=box.DOUBLE)
            )
