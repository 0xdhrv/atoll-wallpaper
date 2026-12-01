import { Button as ButtonPrimitive } from "@base-ui/react/button";
import { cva, type VariantProps } from "class-variance-authority";

import { mergeClassName } from "@/components/ui/styles";

const bordered =
  "border-input bg-transparent text-foreground hover:border-foreground/25 aria-expanded:border-foreground/25";

// Every size keeps a 48px target; `sm` only tightens the label.
const buttonVariants = cva(
  "group/button inline-flex ui-control shrink-0 items-center justify-center border border-transparent bg-clip-padding whitespace-nowrap select-none active:not-aria-[haspopup]:translate-y-px disabled:pointer-events-none disabled:opacity-50 aria-disabled:cursor-not-allowed aria-disabled:opacity-50 aria-invalid:border-destructive motion-reduce:active:translate-y-0 [&_svg]:pointer-events-none [&_svg]:shrink-0 [&_svg:not([class*='size-'])]:size-4",
  {
    variants: {
      variant: {
        unstyled: "",
        default: bordered,
        outline: bordered,
        ghost:
          "bg-transparent text-muted-foreground hover:text-foreground aria-expanded:text-foreground",
        destructive:
          "border-destructive/50 bg-transparent text-destructive hover:border-destructive aria-expanded:border-destructive",
        link: "text-foreground hover:underline",
      },
      size: {
        default: "h-12 gap-2 px-4",
        sm: "h-12 gap-2 px-2 text-sm",
        icon: "size-12",
      },
    },
    defaultVariants: {
      variant: "default",
      size: "default",
    },
  },
);

function Button({
  className,
  variant = "default",
  size = "default",
  ...props
}: ButtonPrimitive.Props & VariantProps<typeof buttonVariants>) {
  return (
    <ButtonPrimitive
      data-slot="button"
      className={
        variant === "unstyled"
          ? className
          : mergeClassName(buttonVariants({ variant, size }), className)
      }
      {...props}
    />
  );
}

export { Button, buttonVariants };
