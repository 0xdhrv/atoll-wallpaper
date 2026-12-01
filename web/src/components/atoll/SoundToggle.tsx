import { Toggle, ToggleIcon } from "@ui-sdk/react/toggle";
import { Volume2, VolumeOff } from "lucide-react";

import { buttonVariants } from "@/components/ui/button";

import { play } from "./sounds";
import { setSound, useAtoll } from "./store";

export function SoundToggle() {
  const sound = useAtoll((s) => s.sound);
  return (
    <Toggle
      aria-label="Sound"
      pressed={sound}
      onPressedChange={(next) => {
        setSound(next);
        if (next) play("on");
      }}
      className={buttonVariants({ variant: "ghost", size: "icon" })}
    >
      <ToggleIcon>{sound ? <Volume2 /> : <VolumeOff />}</ToggleIcon>
    </Toggle>
  );
}
